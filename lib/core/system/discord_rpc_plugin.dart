import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:opendeck_kernel/kernel.dart';

import '../logging/app_logger.dart';

/// Lightweight pure-Dart Discord Rich Presence IPC client (`integration:discord_rpc`).
/// Connects to local Discord Desktop IPC (`discord-ipc-0..9`) on Windows/Unix
/// when Discord is running, and fails silently/gracefully when Discord is closed.
class DiscordRpcService {
  DiscordRpcService({required this.applicationId, this.logHub});

  static const serviceName = 'integration:discord_rpc';

  final String applicationId;
  final AppLogHub? logHub;

  Socket? _unixSocket;
  RandomAccessFile? _winPipe;
  bool _connected = false;
  bool _disposed = false;
  String? _lastSignature;

  bool get isConnected => _connected;

  static Uint8List _encodeFrame(int opcode, Map<String, Object?> payload) {
    final jsonBytes = utf8.encode(jsonEncode(payload));
    final header = ByteData(8)
      ..setInt32(0, opcode, Endian.little)
      ..setInt32(4, jsonBytes.length, Endian.little);
    final out = Uint8List(8 + jsonBytes.length);
    out.setRange(0, 8, header.buffer.asUint8List());
    out.setRange(8, out.length, jsonBytes);
    return out;
  }

  Future<bool> _ensureConnected() async {
    if (_connected) return true;
    if (_disposed || applicationId.trim().isEmpty) return false;

    if (Platform.isWindows) {
      for (var i = 0; i < 10; i++) {
        try {
          final pipe = await File('\\\\.\\pipe\\discord-ipc-$i').open(
            mode: FileMode.append,
          );
          _winPipe = pipe;
          await pipe.writeFrom(
            _encodeFrame(0, <String, Object?>{'v': 1, 'client_id': applicationId}),
          );
          _connected = true;
          logHub?.info('DiscordRPC', 'Подключено к Discord IPC #$i');
          return true;
        } catch (_) {
          // Try next pipe index or stay gracefully disconnected.
        }
      }
      return false;
    }

    final runtimeDir =
        Platform.environment['XDG_RUNTIME_DIR'] ??
        Platform.environment['TMPDIR'] ??
        '/tmp';
    for (var i = 0; i < 10; i++) {
      final path = '$runtimeDir/discord-ipc-$i';
      if (!File(path).existsSync()) continue;
      try {
        final sock = await Socket.connect(
          InternetAddress(path, type: InternetAddressType.unix),
          0,
          timeout: const Duration(milliseconds: 500),
        );
        _unixSocket = sock;
        sock.add(
          _encodeFrame(0, <String, Object?>{'v': 1, 'client_id': applicationId}),
        );
        _connected = true;
        logHub?.info('DiscordRPC', 'Подключено к Discord Unix IPC #$i');
        return true;
      } catch (_) {}
    }
    return false;
  }

  Future<void> updatePresence({
    required String title,
    required String artist,
    required bool isPlaying,
    int positionMs = 0,
    int durationMs = 0,
  }) async {
    if (_disposed || title.trim().isEmpty) return;
    final sig = '$title|$artist|$isPlaying|${durationMs ~/ 1000}';
    if (sig == _lastSignature && _connected) return;
    _lastSignature = sig;

    if (!await _ensureConnected()) return;

    final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final activity = <String, Object?>{
      'details': title.length > 120 ? title.substring(0, 120) : title,
      'state': isPlaying
          ? (artist.isEmpty ? 'OpenDeck Music' : artist)
          : 'На паузе • ${artist.isEmpty ? 'OpenDeck Music' : artist}',
      if (isPlaying && durationMs > 0)
        'timestamps': <String, int>{
          'start': nowSec - (positionMs ~/ 1000),
          'end': nowSec + ((durationMs - positionMs).clamp(0, durationMs) ~/ 1000),
        },
      'assets': <String, String>{
        'large_text': 'OpenDeck Music 2.0',
      },
    };

    final packet = _encodeFrame(1, <String, Object?>{
      'cmd': 'SET_ACTIVITY',
      'args': <String, Object?>{'pid': pid, 'activity': activity},
      'nonce': '${DateTime.now().microsecondsSinceEpoch}',
    });

    try {
      if (_winPipe != null) {
        await _winPipe!.writeFrom(packet);
      } else if (_unixSocket != null) {
        _unixSocket!.add(packet);
      }
    } catch (_) {
      await _disconnect();
    }
  }

  Future<void> _disconnect() async {
    _connected = false;
    try {
      await _winPipe?.close();
    } catch (_) {}
    _winPipe = null;
    try {
      await _unixSocket?.close();
    } catch (_) {}
    _unixSocket = null;
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await _disconnect();
  }
}

class DiscordRpcPlugin implements Plugin {
  DiscordRpcPlugin({this.logHub});

  static const pluginId = 'integration:discord_rpc';
  static const serviceName = DiscordRpcService.serviceName;

  final AppLogHub? logHub;

  @override
  String get id => pluginId;

  @override
  String get version => '1.0.0';

  @override
  Future<void> apply(AppContext ctx) async {
    final appId = ctx.configValue<String>('applicationId', '') ?? '';
    final service = DiscordRpcService(applicationId: appId, logHub: logHub);
    ctx.effect(() {
      ctx.onDisposeAsync(service.dispose);
      ctx.provide<DiscordRpcService>(serviceName, service);
      ctx.listen('player:state_changed', (payload) {
        if (payload is Map) {
          unawaited(
            service.updatePresence(
              title: (payload['title'] as String?) ?? '',
              artist: (payload['artist'] as String?) ?? '',
              isPlaying: (payload['isPlaying'] as bool?) ?? false,
              positionMs: (payload['positionMs'] as int?) ?? 0,
              durationMs: (payload['durationMs'] as int?) ?? 0,
            ),
          );
        }
      });
    });
  }

  @override
  Future<void> dispose() async {}
}
