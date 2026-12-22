import 'dart:ffi' as ffi;
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:opendeck_dsp_engine/audio_engine.dart';
import 'package:opendeck_kernel/kernel.dart';

/// Zero-allocation pooled native buffer implementation of [VisualizerDspService].
///
/// Native input/output C buffers are allocated once on plugin mount and freed
/// deterministically in LIFO order by [EffectScope] when the plugin unmounts.
class PooledRustVisualizerService implements VisualizerDspService {
  PooledRustVisualizerService({
    required this._engine,
    required this.bandCount,
    this.maxFrameSamples = 4096,
  }) : _pcmPtr = calloc<ffi.Float>(maxFrameSamples),
       _outPtr = calloc<ffi.Float>(bandCount),
       _output = Float32List(bandCount);

  final RustAudioEngine _engine;
  @override
  final int bandCount;
  final int maxFrameSamples;

  final ffi.Pointer<ffi.Float> _pcmPtr;
  final ffi.Pointer<ffi.Float> _outPtr;
  final Float32List _output;

  bool _disposed = false;

  bool get isDisposed => _disposed;

  void releaseNativeBuffers() {
    if (_disposed) return;
    _disposed = true;
    calloc.free(_outPtr);
    calloc.free(_pcmPtr);
  }

  @override
  Float32List computeFft(Float32List pcm, int sampleRate) {
    _ensureOpen();
    if (pcm.isEmpty || sampleRate <= 0) {
      _output.fillRange(0, _output.length, 0.0);
      return Float32List.fromList(_output);
    }

    final start = pcm.length > maxFrameSamples
        ? pcm.length - maxFrameSamples
        : 0;
    final len = pcm.length - start;
    _pcmPtr.asTypedList(len).setRange(0, len, pcm, start);

    final written = _engine.computeFftBandsIntoNative(
      pcmPtr: _pcmPtr,
      pcmLen: len,
      sampleRate: sampleRate,
      outPtr: _outPtr,
      outLen: bandCount,
    );
    _output.setRange(0, written, _outPtr.asTypedList(written));
    return Float32List.fromList(_output);
  }

  @override
  Float32List computeRawFft(Float32List pcm, {int? binCount}) {
    _ensureOpen();
    return _engine.computeRawFft(pcm, binCount: binCount);
  }

  @override
  Float32List computeFileFftAt(String filePath, int positionMs) {
    _ensureOpen();
    return _engine.computeFileFftAt(
      filePath,
      positionMs,
      bandCount: bandCount,
    );
  }

  void _ensureOpen() {
    if (_disposed) {
      throw StateError(
        'VisualizerDspService native buffers were released on plugin dispose.',
      );
    }
  }
}

/// Plugin `dsp:visualizer`: provides [VisualizerDspService] with reversible
/// native buffer cleanup tracked by [EffectScope].
class DspVisualizerPlugin implements Plugin {
  DspVisualizerPlugin({RustAudioEngine? engine}) : _injectedEngine = engine;

  static const pluginId = 'dsp:visualizer';
  static const serviceName = 'dsp:visualizer';

  final RustAudioEngine? _injectedEngine;
  PooledRustVisualizerService? _service;

  PooledRustVisualizerService? get activeService => _service;

  @override
  String get id => pluginId;

  @override
  String get version => '0.1.0';

  @override
  Future<void> apply(AppContext ctx) async {
    final libraryPath = ctx.configValue<String>('libraryPath');
    final bandCount = ctx.configValue<int>('bandCount', 32)!;
    final engine =
        _injectedEngine ?? RustAudioEngine.open(libraryPath: libraryPath);

    final service = PooledRustVisualizerService(
      engine: engine,
      bandCount: bandCount,
    );
    _service = service;

    ctx.effect(() {
      ctx.onDispose(() {
        service.releaseNativeBuffers();
        if (identical(_service, service)) {
          _service = null;
        }
      });
      ctx.provide<VisualizerDspService>(serviceName, service);
    });
  }

  @override
  Future<void> dispose() async {}
}
