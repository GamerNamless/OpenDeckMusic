import 'dart:ffi' as ffi;
import 'dart:math' as math;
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
  }) : assert(bandCount > 0),
       assert(maxFrameSamples > 0),
       _output = Float32List(bandCount) {
    if (bandCount <= 0 || maxFrameSamples <= 0) {
      throw ArgumentError('bandCount and maxFrameSamples must be > 0');
    }
    _pcmPtr = calloc<ffi.Float>(maxFrameSamples);
    try {
      _outPtr = calloc<ffi.Float>(bandCount);
    } catch (_) {
      calloc.free(_pcmPtr);
      rethrow;
    }
  }

  final RustAudioEngine _engine;
  @override
  final int bandCount;
  final int maxFrameSamples;

  late final ffi.Pointer<ffi.Float> _pcmPtr;
  late final ffi.Pointer<ffi.Float> _outPtr;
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
    if (written > 0) {
      _output.setRange(0, written, _outPtr.asTypedList(written));
    }
    if (written < bandCount) {
      _output.fillRange(written, bandCount, 0.0);
    }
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

/// Lightweight pure-Dart fallback visualizer service when native Rust `.so` is
/// absent (e.g., local Android APK built without `cargo-ndk`).
class _FallbackDartVisualizerService implements VisualizerDspService {
  _FallbackDartVisualizerService({required this.bandCount});

  @override
  final int bandCount;

  @override
  Float32List computeFft(Float32List pcm, int sampleRate) {
    if (bandCount <= 0) return Float32List(0);
    final out = Float32List(bandCount);
    if (pcm.isEmpty || sampleRate <= 0) return out;
    final n = math.min(pcm.length, 256);
    final start = pcm.length - n;
    for (var b = 0; b < bandCount; b++) {
      final freq = 45.0 * math.pow(12000.0 / 45.0, b / math.max(1, bandCount - 1));
      final omega = 2.0 * math.pi * freq / sampleRate;
      var re = 0.0;
      var im = 0.0;
      for (var i = 0; i < n; i++) {
        final w = n > 1
            ? 0.5 - 0.5 * math.cos(2.0 * math.pi * i / (n - 1))
            : 1.0;
        final s = pcm[start + i] * w;
        final a = omega * i;
        re += s * math.cos(a);
        im -= s * math.sin(a);
      }
      final mag = math.sqrt(re * re + im * im) / (n * 0.085);
      out[b] = math.pow(mag.clamp(0.0, 1.4), 0.72).toDouble().clamp(0.0, 1.0);
    }
    return out;
  }

  @override
  Float32List computeRawFft(Float32List pcm, {int? binCount}) =>
      computeFft(pcm, 44100);

  @override
  Float32List computeFileFftAt(String filePath, int positionMs) =>
      Float32List(bandCount);
}

/// Plugin `dsp:visualizer`: provides [VisualizerDspService] with reversible
/// native buffer cleanup tracked by [EffectScope], falling back gracefully to
/// pure-Dart DSP if native library is unavailable on mobile.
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
    RustAudioEngine? engine;
    try {
      engine =
          _injectedEngine ?? RustAudioEngine.open(libraryPath: libraryPath);
    } catch (_) {
      engine = null;
    }

    if (engine == null) {
      ctx.provide<VisualizerDspService>(
        serviceName,
        _FallbackDartVisualizerService(bandCount: bandCount),
      );
      return;
    }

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
