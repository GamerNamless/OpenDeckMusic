import 'dart:async';

import 'package:opendeck_kernel/kernel.dart';

/// Simulated resource handle (mirrors an open file, socket, or native handle)
/// used to assert zero resource leaks on plugin unmount.
class StubResourceHandle {
  StubResourceHandle(this.name);

  final String name;
  bool _closed = false;

  bool get isOpen => !_closed;

  void close() {
    _closed = true;
  }
}

/// Service exposed by [StubProbePlugin] under key `stub:probe`.
class StubProbeService {
  StubProbeService({required this.label});

  final String label;
  int tickCount = 0;
  int pingCount = 0;
}

/// Stage 0.5 diagnostic stub plugin proving mount/dispose lifecycle,
/// YAML config delivery, event bus subscriptions, timers, and LIFO cleanup
/// with zero leaks.
class StubProbePlugin implements Plugin {
  StubProbePlugin({List<String>? traceLog}) : _traceLog = traceLog ?? <String>[];

  static const pluginId = 'dev:stub_probe';
  static const serviceName = 'stub:probe';

  final List<String> _traceLog;
  final List<StubResourceHandle> _handles = <StubResourceHandle>[];

  Timer? _timer;
  void Function()? _cancelPingListener;
  bool _disposeCalled = false;

  List<String> get traceLog => List<String>.unmodifiable(_traceLog);
  bool get disposeCalled => _disposeCalled;
  bool get hasActiveTimer => _timer?.isActive ?? false;
  int get openHandleCount => _handles.where((handle) => handle.isOpen).length;

  @override
  String get id => pluginId;

  @override
  String get version => '0.1.0';

  @override
  Future<void> apply(AppContext ctx) async {
    _disposeCalled = false;
    final label = ctx.configValue<String>('probeLabel', 'default-probe')!;
    final tickMs = ctx.configValue<int>('tickMs', 500)!;

    final service = StubProbeService(label: label);
    ctx.provide<StubProbeService>(serviceName, service);
    _traceLog.add('provide:$label');

    ctx.effect(() {
      final handle = StubResourceHandle('handle:$label');
      _handles.add(handle);
      ctx.onDispose(() {
        handle.close();
        _traceLog.add('close_handle');
      });

      if (tickMs > 0) {
        _timer = ctx.trackTimer(
          Timer.periodic(Duration(milliseconds: tickMs), (_) {
            service.tickCount++;
          }),
        );
        ctx.onDispose(() {
          _traceLog.add('timer_disposed');
        });
      }

      _cancelPingListener = ctx.listen('stub:ping', (payload) {
        service.pingCount++;
        ctx.emit('stub:pong', '$label:$payload');
      });
      ctx.onDispose(() {
        _traceLog.add('ping_listener_disposed');
      });
    });

    assert(_cancelPingListener != null);
  }

  @override
  Future<void> dispose() async {
    _disposeCalled = true;
    _traceLog.add('plugin_dispose');
  }
}
