import 'dart:math' as math;
import 'dart:typed_data';

import 'package:opendeck_dsp_engine/audio_engine.dart';
import 'package:opendeck_kernel/kernel.dart';

class _RustBpmService implements BpmAnalyzerService {
  _RustBpmService(this._engine);

  final RustAudioEngine _engine;

  @override
  double analyzeBpm(Float32List pcm, int sampleRate) =>
      _engine.analyzeBpm(pcm, sampleRate);

  @override
  double analyzeFileBpm(String filePath) => _engine.analyzeFileBpm(filePath);

  @override
  Future<double> analyzeFileBpmAsync(String filePath) =>
      _engine.analyzeFileBpmAsync(filePath);

  @override
  bool detectSilence(Float32List pcm, {double thresholdDb = -50.0}) =>
      _engine.detectSilence(pcm, thresholdDb: thresholdDb);
}

/// Pure-Dart fallback used on mobile builds packaged without native JNI `.so`.
class _FallbackDartBpmService implements BpmAnalyzerService {
  @override
  double analyzeBpm(Float32List pcm, int sampleRate) {
    if (pcm.length < 2048 || sampleRate <= 0) return 0.0;
    const hop = 512;
    final frames = pcm.length ~/ hop;
    if (frames < 32) return 0.0;
    final env = Float64List(frames);
    for (var f = 0; f < frames; f++) {
      var sum = 0.0;
      final base = f * hop;
      for (var i = 0; i < hop; i++) {
        final s = pcm[base + i];
        sum += s * s;
      }
      env[f] = math.sqrt(sum / hop);
    }
    final envRate = sampleRate / hop;
    final minLag = math.max(1, (envRate * 60.0 / 200.0).round());
    final maxLag = math.min(frames ~/ 2, (envRate * 60.0 / 60.0).round());
    var bestLag = 0;
    var bestCorr = -1.0;
    for (var lag = minLag; lag <= maxLag; lag++) {
      var corr = 0.0;
      for (var i = 0; i < frames - lag; i++) {
        corr += env[i] * env[i + lag];
      }
      if (corr > bestCorr) {
        bestCorr = corr;
        bestLag = lag;
      }
    }
    if (bestLag <= 0 || bestCorr <= 1e-6) return 0.0;
    return (envRate * 60.0) / bestLag;
  }

  @override
  double analyzeFileBpm(String filePath) => 0.0;

  @override
  Future<double> analyzeFileBpmAsync(String filePath) async => 0.0;

  @override
  bool detectSilence(Float32List pcm, {double thresholdDb = -50.0}) {
    if (pcm.isEmpty) return true;
    var sumSq = 0.0;
    for (var i = 0; i < pcm.length; i++) {
      final s = pcm[i];
      sumSq += s * s;
    }
    final rms = math.sqrt(sumSq / pcm.length);
    if (rms <= 1e-9) return true;
    final db = 20.0 * (math.log(rms) / math.ln10);
    return db < thresholdDb;
  }
}

/// Plugin `dsp:bpm`: provides [BpmAnalyzerService] backed by native Rust FFI
/// with automatic pure-Dart fallback when native JNI binary is unavailable.
class DspBpmPlugin implements Plugin {
  DspBpmPlugin({RustAudioEngine? engine}) : _injectedEngine = engine;

  static const pluginId = 'dsp:bpm';
  static const serviceName = 'dsp:bpm';

  final RustAudioEngine? _injectedEngine;

  @override
  String get id => pluginId;

  @override
  String get version => '0.1.0';

  @override
  Future<void> apply(AppContext ctx) async {
    final libraryPath = ctx.configValue<String>('libraryPath');
    try {
      final engine =
          _injectedEngine ?? RustAudioEngine.open(libraryPath: libraryPath);
      ctx.provide<BpmAnalyzerService>(serviceName, _RustBpmService(engine));
    } catch (_) {
      ctx.provide<BpmAnalyzerService>(serviceName, _FallbackDartBpmService());
    }
  }

  @override
  Future<void> dispose() async {}
}
