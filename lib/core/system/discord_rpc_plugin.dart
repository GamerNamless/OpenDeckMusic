import 'dart:async';
import 'dart:convert';
import 'dart:ffi' as ffi;
import 'dart:io';
import 'dart:typed_data';

import 'package:opendeck_kernel/kernel.dart';

import '../logging/app_logger.dart';

// Lightweight Win32 kernel32 FFI bindings for duplex Discord named pipes
// (`\\.\pipe\discord-ipc-0..9`) without requiring external packages.
typedef _GetProcessHeapNative = ffi.IntPtr Function();
typedef _GetProcessHeapDart = int Function();

typedef _HeapAllocNative =
    ffi.Pointer<ffi.Void> Function(ffi.IntPtr, ffi.Uint32, ffi.Size);
typedef _HeapAllocDart = ffi.Pointer<ffi.Void> Function(int, int, int);

typedef _HeapFreeNative =
    ffi.Int32 Function(ffi.IntPtr, ffi.Uint32, ffi.Pointer<ffi.Void>);
typedef _HeapFreeDart = int Function(int, int, ffi.Pointer<ffi.Void>);

typedef _CreateFileWNative =
    ffi.IntPtr Function(
      ffi.Pointer<ffi.Uint16>,
      ffi.Uint32,
      ffi.Uint32,
      ffi.Pointer<ffi.Void>,
      ffi.Uint32,
      ffi.Uint32,
      ffi.IntPtr,
    );
typedef _CreateFileWDart =
    int Function(
      ffi.Pointer<ffi.Uint16>,
      int,
      int,
      ffi.Pointer<ffi.Void>,
      int,
      int,
      int,
    );

typedef _WriteFileNative =
    ffi.Int32 Function(
      ffi.IntPtr,
      ffi.Pointer<ffi.Uint8>,
      ffi.Uint32,
      ffi.Pointer<ffi.Uint32>,
      ffi.Pointer<ffi.Void>,
    );
typedef _WriteFileDart =
    int Function(
      int,
      ffi.Pointer<ffi.Uint8>,
      int,
      ffi.Pointer<ffi.Uint32>,
      ffi.Pointer<ffi.Void>,
    );

typedef _PeekNamedPipeNative =
    ffi.Int32 Function(
      ffi.IntPtr,
      ffi.Pointer<ffi.Void>,
      ffi.Uint32,
      ffi.Pointer<ffi.Uint32>,
      ffi.Pointer<ffi.Uint32>,
      ffi.Pointer<ffi.Uint32>,
    );
typedef _PeekNamedPipeDart =
    int Function(
      int,
      ffi.Pointer<ffi.Void>,
      int,
      ffi.Pointer<ffi.Uint32>,
      ffi.Pointer<ffi.Uint32>,
      ffi.Pointer<ffi.Uint32>,
    );

typedef _ReadFileNative =
    ffi.Int32 Function(
      ffi.IntPtr,
      ffi.Pointer<ffi.Uint8>,
      ffi.Uint32,
      ffi.Pointer<ffi.Uint32>,
      ffi.Pointer<ffi.Void>,
    );
typedef _ReadFileDart =
    int Function(
      int,
      ffi.Pointer<ffi.Uint8>,
      int,
      ffi.Pointer<ffi.Uint32>,
      ffi.Pointer<ffi.Void>,
    );

typedef _CloseHandleNative = ffi.Int32 Function(ffi.IntPtr);
typedef _CloseHandleDart = int Function(int);

class _Win32PipeClient {
  _Win32PipeClient._(this._handle);

  static const int _invalidHandle = -1;
  static const int _genericRead = 0x80000000;
  static const int _genericWrite = 0x40000000;
  static const int _openExisting = 3;
  static const int _heapZeroMemory = 0x00000008;

  static ffi.DynamicLibrary? _k32;
  static _GetProcessHeapDart? _getProcessHeap;
  static _HeapAllocDart? _heapAlloc;
  static _HeapFreeDart? _heapFree;
  static _CreateFileWDart? _createFileW;
  static _WriteFileDart? _writeFile;
  static _PeekNamedPipeDart? _peekNamedPipe;
  static _ReadFileDart? _readFile;
  static _CloseHandleDart? _closeHandle;

  static void _ensureLoaded() {
    if (_k32 != null) return;
    final lib = ffi.DynamicLibrary.open('kernel32.dll');
    _getProcessHeap = lib
        .lookupFunction<_GetProcessHeapNative, _GetProcessHeapDart>(
          'GetProcessHeap',
        );
    _heapAlloc = lib.lookupFunction<_HeapAllocNative, _HeapAllocDart>(
      'HeapAlloc',
    );
    _heapFree = lib.lookupFunction<_HeapFreeNative, _HeapFreeDart>('HeapFree');
    _createFileW = lib.lookupFunction<_CreateFileWNative, _CreateFileWDart>(
      'CreateFileW',
    );
    _writeFile = lib.lookupFunction<_WriteFileNative, _WriteFileDart>(
      'WriteFile',
    );
    _peekNamedPipe = lib
        .lookupFunction<_PeekNamedPipeNative, _PeekNamedPipeDart>(
          'PeekNamedPipe',
        );
    _readFile = lib.lookupFunction<_ReadFileNative, _ReadFileDart>('ReadFile');
    _closeHandle = lib.lookupFunction<_CloseHandleNative, _CloseHandleDart>(
      'CloseHandle',
    );
    _k32 = lib;
  }

  static ffi.Pointer<ffi.Void> _alloc(int byteCount) {
    final heap = _getProcessHeap!();
    final ptr = _heapAlloc!(heap, _heapZeroMemory, byteCount);
    if (ptr.address == 0) {
      throw StateError('Win32 HeapAlloc failed');
    }
    return ptr;
  }

  static void _free(ffi.Pointer<ffi.Void> ptr) {
    if (ptr.address == 0) return;
    _heapFree!(_getProcessHeap!(), 0, ptr);
  }

  static _Win32PipeClient? tryOpen(String pipeName) {
    _ensureLoaded();
    final units = pipeName.codeUnits;
    final nameBuf = _alloc((units.length + 1) * 2).cast<ffi.Uint16>();
    try {
      final view = nameBuf.asTypedList(units.length + 1);
      for (var i = 0; i < units.length; i++) {
        view[i] = units[i];
      }
      view[units.length] = 0;
      final handle = _createFileW!(
        nameBuf,
        _genericRead | _genericWrite,
        0,
        ffi.nullptr,
        _openExisting,
        0,
        0,
      );
      if (handle == _invalidHandle || handle == 0) return null;
      return _Win32PipeClient._(handle);
    } finally {
      _free(nameBuf.cast<ffi.Void>());
    }
  }

  int _handle;
  bool get isOpen => _handle != _invalidHandle && _handle != 0;

  bool writeAll(Uint8List bytes) {
    if (!isOpen || bytes.isEmpty) return false;
    final buf = _alloc(bytes.length).cast<ffi.Uint8>();
    final writtenPtr = _alloc(4).cast<ffi.Uint32>();
    try {
      buf.asTypedList(bytes.length).setAll(0, bytes);
      var offset = 0;
      while (offset < bytes.length) {
        final ok = _writeFile!(
          _handle,
          ffi.Pointer<ffi.Uint8>.fromAddress(buf.address + offset),
          bytes.length - offset,
          writtenPtr,
          ffi.nullptr,
        );
        if (ok == 0) return false;
        final n = writtenPtr.value;
        if (n <= 0) return false;
        offset += n;
      }
      return true;
    } finally {
      _free(writtenPtr.cast<ffi.Void>());
      _free(buf.cast<ffi.Void>());
    }
  }

  /// Non-blocking drain of any pending Discord IPC response frames so the
  /// duplex named pipe buffer never fills up and stalls Discord.
  void drainAvailable() {
    if (!isOpen) return;
    final availPtr = _alloc(4).cast<ffi.Uint32>();
    final readPtr = _alloc(4).cast<ffi.Uint32>();
    final scratch = _alloc(4096).cast<ffi.Uint8>();
    try {
      for (var iter = 0; iter < 8; iter++) {
        availPtr.value = 0;
        final ok = _peekNamedPipe!(
          _handle,
          ffi.nullptr,
          0,
          ffi.nullptr,
          availPtr,
          ffi.nullptr,
        );
        if (ok == 0 || availPtr.value == 0) break;
        final toRead = availPtr.value > 4096 ? 4096 : availPtr.value;
        final readOk = _readFile!(
          _handle,
          scratch,
          toRead,
          readPtr,
          ffi.nullptr,
        );
        if (readOk == 0 || readPtr.value == 0) break;
      }
    } finally {
      _free(scratch.cast<ffi.Void>());
      _free(readPtr.cast<ffi.Void>());
      _free(availPtr.cast<ffi.Void>());
    }
  }

  void close() {
    if (!isOpen) return;
    final h = _handle;
    _handle = _invalidHandle;
    try {
      _closeHandle!(h);
    } catch (_) {}
  }
}

/// Lightweight pure-Dart Discord Rich Presence IPC client (`integration:discord_rpc`).
/// Connects to local Discord Desktop IPC (`discord-ipc-0..9`) on Windows/Unix
/// when Discord is running, and fails silently/gracefully when Discord is closed.
class DiscordRpcService {
  DiscordRpcService({required this.applicationId, this.logHub});

  static const serviceName = 'integration:discord_rpc';

  final String applicationId;
  final AppLogHub? logHub;

  Socket? _unixSocket;
  StreamSubscription<Uint8List>? _unixSub;
  _Win32PipeClient? _winPipe;
  bool _connected = false;
  bool _disposed = false;
  String? _lastSignature;
  DateTime? _nextReconnectAllowedAt;
  int _reconnectBackoffSec = 5;
  Future<void> _opChain = Future<void>.value();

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

  static String _clampField(String raw, String fallback) {
    var trimmed = raw.trim();
    if (trimmed.isEmpty) trimmed = fallback;
    if (trimmed.length < 2) trimmed = '$trimmed ';
    if (trimmed.length > 128) trimmed = trimmed.substring(0, 128);
    return trimmed;
  }

  void _recordConnectFailure() {
    _nextReconnectAllowedAt = DateTime.now().add(
      Duration(seconds: _reconnectBackoffSec),
    );
    _reconnectBackoffSec = (_reconnectBackoffSec * 2).clamp(5, 60);
  }

  void _recordConnectSuccess() {
    _nextReconnectAllowedAt = null;
    _reconnectBackoffSec = 5;
  }

  Future<bool> _ensureConnected() async {
    if (_connected) return true;
    if (_disposed || applicationId.trim().isEmpty) return false;
    final blockedUntil = _nextReconnectAllowedAt;
    if (blockedUntil != null && DateTime.now().isBefore(blockedUntil)) {
      return false;
    }

    final handshake = _encodeFrame(0, <String, Object?>{
      'v': 1,
      'client_id': applicationId.trim(),
    });

    if (Platform.isWindows) {
      for (var i = 0; i < 10; i++) {
        _Win32PipeClient? pipe;
        try {
          pipe = _Win32PipeClient.tryOpen('\\\\.\\pipe\\discord-ipc-$i');
          if (pipe == null) continue;
          if (!pipe.writeAll(handshake)) {
            pipe.close();
            continue;
          }
          await Future<void>.delayed(const Duration(milliseconds: 40));
          pipe.drainAvailable();
          if (_disposed) {
            pipe.close();
            return false;
          }
          _winPipe = pipe;
          _connected = true;
          _recordConnectSuccess();
          logHub?.info('DiscordRPC', 'Подключено к Discord IPC #$i');
          return true;
        } catch (_) {
          pipe?.close();
        }
      }
      _recordConnectFailure();
      return false;
    }

    final runtimeDir =
        Platform.environment['XDG_RUNTIME_DIR'] ??
        Platform.environment['TMPDIR'] ??
        '/tmp';
    for (var i = 0; i < 10; i++) {
      final path = '$runtimeDir/discord-ipc-$i';
      if (FileSystemEntity.typeSync(path) !=
          FileSystemEntityType.unixDomainSock) {
        continue;
      }
      Socket? sock;
      try {
        sock = await Socket.connect(
          InternetAddress(path, type: InternetAddressType.unix),
          0,
          timeout: const Duration(milliseconds: 500),
        );
        if (_disposed) {
          await sock.close();
          return false;
        }
        _unixSocket = sock;
        _unixSub = sock.listen(
          (_) {},
          onError: (_) => unawaited(_disconnect()),
          onDone: () => unawaited(_disconnect()),
          cancelOnError: true,
        );
        sock.add(handshake);
        await sock.flush().timeout(const Duration(milliseconds: 500));
        _connected = true;
        _recordConnectSuccess();
        logHub?.info('DiscordRPC', 'Подключено к Discord Unix IPC #$i');
        return true;
      } catch (_) {
        try {
          await sock?.close();
        } catch (_) {}
      }
    }
    _recordConnectFailure();
    return false;
  }

  Future<void> updatePresence({
    required String title,
    required String artist,
    required bool isPlaying,
    int positionMs = 0,
    int durationMs = 0,
  }) {
    final next = _opChain.then(
      (_) => _updatePresenceImpl(
        title: title,
        artist: artist,
        isPlaying: isPlaying,
        positionMs: positionMs,
        durationMs: durationMs,
      ),
    );
    _opChain = next.catchError((_) {});
    return next;
  }

  Future<void> _updatePresenceImpl({
    required String title,
    required String artist,
    required bool isPlaying,
    int positionMs = 0,
    int durationMs = 0,
  }) async {
    if (_disposed || title.trim().isEmpty) return;
    final sig = '$title|$artist|$isPlaying|${durationMs ~/ 1000}';
    if (sig == _lastSignature && _connected) return;

    if (!await _ensureConnected()) return;

    final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final cleanArtist = artist.trim().isEmpty ? 'OpenDeck Music' : artist.trim();
    final activity = <String, Object?>{
      'details': _clampField(title, 'OpenDeck Music'),
      'state': _clampField(
        isPlaying ? cleanArtist : 'На паузе • $cleanArtist',
        'OpenDeck Music',
      ),
      if (isPlaying && durationMs > 0)
        'timestamps': <String, int>{
          'start': nowSec - (positionMs ~/ 1000),
          'end': nowSec + ((durationMs - positionMs).clamp(0, durationMs) ~/ 1000),
        },
      'assets': <String, String>{'large_text': 'OpenDeck Music'},
    };

    final packet = _encodeFrame(1, <String, Object?>{
      'cmd': 'SET_ACTIVITY',
      'args': <String, Object?>{'pid': pid, 'activity': activity},
      'nonce': '${DateTime.now().microsecondsSinceEpoch}',
    });

    try {
      if (_winPipe != null) {
        if (!_winPipe!.writeAll(packet)) {
          throw const SocketException('Discord named pipe write failed');
        }
        _winPipe!.drainAvailable();
      } else if (_unixSocket != null) {
        _unixSocket!.add(packet);
        await _unixSocket!.flush().timeout(const Duration(seconds: 1));
      }
      _lastSignature = sig;
    } catch (_) {
      _lastSignature = null;
      await _disconnect();
    }
  }

  Future<void> _disconnect() async {
    _connected = false;
    _winPipe?.close();
    _winPipe = null;
    try {
      await _unixSub?.cancel();
    } catch (_) {}
    _unixSub = null;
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
