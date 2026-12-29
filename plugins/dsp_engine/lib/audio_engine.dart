import 'dart:convert';
import 'dart:ffi' as ffi;
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

/// Shared DSP contract for BPM analysis plugins (`dsp:bpm`).
abstract interface class BpmAnalyzerService {
  double analyzeBpm(Float32List pcm, int sampleRate);
  double analyzeFileBpm(String filePath);
  Future<double> analyzeFileBpmAsync(String filePath);
  bool detectSilence(Float32List pcm, {double thresholdDb = -50.0});
}

/// Shared DSP contract for real-time FFT visualization plugins (`dsp:visualizer`).
abstract interface class VisualizerDspService {
  int get bandCount;
  Float32List computeFft(Float32List pcm, int sampleRate);
  Float32List computeRawFft(Float32List pcm, {int? binCount});
  Float32List computeFileFftAt(String filePath, int positionMs);
}

/// Unified DSP service contract combining BPM, FFT, and silence detection.
abstract interface class DspService
    implements BpmAnalyzerService, VisualizerDspService {}

// Native C-ABI typedefs matching `native/rust_audio_engine/src/lib.rs`.
typedef _AbiVersionNative = ffi.Uint32 Function();
typedef _AbiVersionDart = int Function();

typedef _AnalyzeBpmNative =
    ffi.Float Function(ffi.Pointer<ffi.Float>, ffi.Size, ffi.Uint32);
typedef _AnalyzeBpmDart =
    double Function(ffi.Pointer<ffi.Float>, int, int);

typedef _ComputeFftNative =
    ffi.Size Function(
      ffi.Pointer<ffi.Float>,
      ffi.Size,
      ffi.Uint32,
      ffi.Pointer<ffi.Float>,
      ffi.Size,
    );
typedef _ComputeFftDart =
    int Function(
      ffi.Pointer<ffi.Float>,
      int,
      int,
      ffi.Pointer<ffi.Float>,
      int,
    );

typedef _ComputeRawFftNative =
    ffi.Size Function(
      ffi.Pointer<ffi.Float>,
      ffi.Size,
      ffi.Pointer<ffi.Float>,
      ffi.Size,
    );
typedef _ComputeRawFftDart =
    int Function(ffi.Pointer<ffi.Float>, int, ffi.Pointer<ffi.Float>, int);

typedef _DetectSilenceNative =
    ffi.Int32 Function(ffi.Pointer<ffi.Float>, ffi.Size, ffi.Float);
typedef _DetectSilenceDart =
    int Function(ffi.Pointer<ffi.Float>, int, double);

typedef _AnalyzeFileBpmNative =
    ffi.Float Function(ffi.Pointer<ffi.Uint8>, ffi.Size);
typedef _AnalyzeFileBpmDart = double Function(ffi.Pointer<ffi.Uint8>, int);

typedef _ComputeFileFftAtNative =
    ffi.Size Function(
      ffi.Pointer<ffi.Uint8>,
      ffi.Size,
      ffi.Uint64,
      ffi.Pointer<ffi.Float>,
      ffi.Size,
    );
typedef _ComputeFileFftAtDart =
    int Function(
      ffi.Pointer<ffi.Uint8>,
      int,
      int,
      ffi.Pointer<ffi.Float>,
      int,
    );

/// Direct `dart:ffi` wrapper over the Pure-Rust `rust_audio_engine` library.
class RustAudioEngine {
  RustAudioEngine._(this._library, this.resolvedPath) {
    _abiVersion = _library.lookupFunction<_AbiVersionNative, _AbiVersionDart>(
      'engine_abi_version',
    );
    _analyzeBpm = _library.lookupFunction<_AnalyzeBpmNative, _AnalyzeBpmDart>(
      'analyze_bpm',
    );
    _computeFft = _library.lookupFunction<_ComputeFftNative, _ComputeFftDart>(
      'compute_fft',
    );
    _computeRawFft = _library
        .lookupFunction<_ComputeRawFftNative, _ComputeRawFftDart>(
          'compute_raw_fft',
        );
    _detectSilence = _library
        .lookupFunction<_DetectSilenceNative, _DetectSilenceDart>(
          'detect_silence',
        );
    _analyzeFileBpm = _library
        .lookupFunction<_AnalyzeFileBpmNative, _AnalyzeFileBpmDart>(
          'analyze_file_bpm',
        );
    _computeFileFftAt = _library
        .lookupFunction<_ComputeFileFftAtNative, _ComputeFileFftAtDart>(
          'compute_file_fft_at',
        );

    final abi = _abiVersion();
    if (abi != expectedAbiVersion) {
      throw StateError(
        'Incompatible rust_audio_engine ABI version: expected $expectedAbiVersion, got $abi.',
      );
    }
  }

  static const int expectedAbiVersion = 1;

  final ffi.DynamicLibrary _library;
  final String? resolvedPath;

  late final _AbiVersionDart _abiVersion;
  late final _AnalyzeBpmDart _analyzeBpm;
  late final _ComputeFftDart _computeFft;
  late final _ComputeRawFftDart _computeRawFft;
  late final _DetectSilenceDart _detectSilence;
  late final _AnalyzeFileBpmDart _analyzeFileBpm;
  late final _ComputeFileFftAtDart _computeFileFftAt;

  int get abiVersion => _abiVersion();

  /// Opens `rust_audio_engine` for the current platform, optionally from an
  /// explicit [libraryPath].
  factory RustAudioEngine.open({String? libraryPath}) {
    if (libraryPath != null && libraryPath.isNotEmpty) {
      return RustAudioEngine._(
        ffi.DynamicLibrary.open(libraryPath),
        libraryPath,
      );
    }

    if (Platform.isIOS) {
      return RustAudioEngine._(ffi.DynamicLibrary.process(), null);
    }

    final candidates = _defaultLibraryCandidates();
    Object? lastError;
    for (final candidate in candidates) {
      try {
        return RustAudioEngine._(ffi.DynamicLibrary.open(candidate), candidate);
      } catch (error) {
        lastError = error;
      }
    }

    throw StateError(
      'Unable to load native rust_audio_engine library. Tried: '
      '${candidates.join(', ')}. Last error: $lastError',
    );
  }

  static List<String> _defaultLibraryCandidates() {
    final fileName = switch (Platform.operatingSystem) {
      'windows' => 'rust_audio_engine.dll',
      'macos' => 'librust_audio_engine.dylib',
      _ => 'librust_audio_engine.so',
    };

    final exeDir = File(Platform.resolvedExecutable).parent.path;
    final sep = Platform.pathSeparator;
    final candidates = <String>[
      '$exeDir$sep$fileName',
      fileName,
    ];

    // Development / `dart test` / `flutter test` workspace fallback paths.
    final relBases = <String>[
      'native${sep}rust_audio_engine${sep}target${sep}release$sep$fileName',
      '..${sep}native${sep}rust_audio_engine${sep}target${sep}release$sep$fileName',
      '..$sep..${sep}native${sep}rust_audio_engine${sep}target${sep}release$sep$fileName',
      'native${sep}rust_audio_engine${sep}target${sep}debug$sep$fileName',
      '..$sep..${sep}native${sep}rust_audio_engine${sep}target${sep}debug$sep$fileName',
    ];
    for (final rel in relBases) {
      if (File(rel).existsSync()) {
        candidates.add(File(rel).absolute.path);
      }
    }
    return candidates;
  }

  /// Estimates tempo in BPM from mono `f32` PCM samples.
  double analyzeBpm(Float32List pcm, int sampleRate) {
    if (pcm.isEmpty || sampleRate <= 0) return 0.0;
    final ptr = calloc<ffi.Float>(pcm.length);
    try {
      ptr.asTypedList(pcm.length).setAll(0, pcm);
      return _analyzeBpm(ptr, pcm.length, sampleRate);
    } finally {
      calloc.free(ptr);
    }
  }

  /// Decodes a local/cached audio file via Symphonia in Rust and estimates BPM.
  double analyzeFileBpm(String filePath) {
    final encoded = utf8.encode(filePath);
    if (encoded.isEmpty) return 0.0;
    final ptr = calloc<ffi.Uint8>(encoded.length);
    try {
      ptr.asTypedList(encoded.length).setAll(0, encoded);
      return _analyzeFileBpm(ptr, encoded.length);
    } finally {
      calloc.free(ptr);
    }
  }

  /// Non-blocking [analyzeFileBpm] executed on a background Dart [Isolate].
  Future<double> analyzeFileBpmAsync(String filePath) {
    final libPath = resolvedPath;
    return Isolate.run(() {
      final engine = RustAudioEngine.open(libraryPath: libPath);
      return engine.analyzeFileBpm(filePath);
    });
  }

  /// Computes normalized `[0.0, 1.0]` logarithmic equalizer bands from PCM.
  Float32List computeFftBands(
    Float32List pcm,
    int sampleRate, {
    int bandCount = 32,
  }) {
    if (pcm.isEmpty || bandCount <= 0 || sampleRate <= 0) {
      return Float32List(0);
    }
    final inPtr = calloc<ffi.Float>(pcm.length);
    ffi.Pointer<ffi.Float>? outPtr;
    try {
      outPtr = calloc<ffi.Float>(bandCount);
      inPtr.asTypedList(pcm.length).setAll(0, pcm);
      final written = _computeFft(
        inPtr,
        pcm.length,
        sampleRate,
        outPtr,
        bandCount,
      );
      return Float32List.fromList(outPtr.asTypedList(written));
    } finally {
      calloc.free(inPtr);
      if (outPtr != null) calloc.free(outPtr);
    }
  }

  /// Zero-allocation helper for caller-owned native buffers (used by 60 FPS
  /// visualizer plugin to avoid per-frame native allocations).
  int computeFftBandsIntoNative({
    required ffi.Pointer<ffi.Float> pcmPtr,
    required int pcmLen,
    required int sampleRate,
    required ffi.Pointer<ffi.Float> outPtr,
    required int outLen,
  }) {
    if (pcmLen <= 0 || outLen <= 0 || sampleRate <= 0) return 0;
    return _computeFft(pcmPtr, pcmLen, sampleRate, outPtr, outLen);
  }

  /// Computes raw linear FFT magnitudes for testing and spectrum analysis.
  Float32List computeRawFft(Float32List pcm, {int? binCount}) {
    if (pcm.isEmpty || (binCount != null && binCount <= 0)) {
      return Float32List(0);
    }
    final targetBins = binCount ?? (pcm.length ~/ 2).clamp(128, 2048);
    final inPtr = calloc<ffi.Float>(pcm.length);
    ffi.Pointer<ffi.Float>? outPtr;
    try {
      outPtr = calloc<ffi.Float>(targetBins);
      inPtr.asTypedList(pcm.length).setAll(0, pcm);
      final written = _computeRawFft(inPtr, pcm.length, outPtr, targetBins);
      return Float32List.fromList(outPtr.asTypedList(written));
    } finally {
      calloc.free(inPtr);
      if (outPtr != null) calloc.free(outPtr);
    }
  }

  /// Decodes an audio window at [positionMs] from [filePath] and returns
  /// normalized equalizer bands synced to playback position.
  Float32List computeFileFftAt(
    String filePath,
    int positionMs, {
    int bandCount = 32,
  }) {
    final encoded = utf8.encode(filePath);
    if (encoded.isEmpty || bandCount <= 0) return Float32List(0);
    final pathPtr = calloc<ffi.Uint8>(encoded.length);
    ffi.Pointer<ffi.Float>? outPtr;
    try {
      outPtr = calloc<ffi.Float>(bandCount);
      pathPtr.asTypedList(encoded.length).setAll(0, encoded);
      final written = _computeFileFftAt(
        pathPtr,
        encoded.length,
        positionMs < 0 ? 0 : positionMs,
        outPtr,
        bandCount,
      );
      return Float32List.fromList(outPtr.asTypedList(written));
    } finally {
      calloc.free(pathPtr);
      if (outPtr != null) calloc.free(outPtr);
    }
  }

  /// Returns `true` when PCM RMS level is below [thresholdDb].
  bool detectSilence(Float32List pcm, {double thresholdDb = -50.0}) {
    if (pcm.isEmpty) return true;
    final ptr = calloc<ffi.Float>(pcm.length);
    try {
      ptr.asTypedList(pcm.length).setAll(0, pcm);
      final result = _detectSilence(ptr, pcm.length, thresholdDb);
      if (result < 0) {
        throw StateError('Rust detect_silence failed (code=$result).');
      }
      return result == 1;
    } finally {
      calloc.free(ptr);
    }
  }
}
