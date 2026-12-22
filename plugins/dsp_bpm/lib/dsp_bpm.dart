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

/// Plugin `dsp:bpm`: provides [BpmAnalyzerService] backed by native Rust FFI.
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
    final engine =
        _injectedEngine ?? RustAudioEngine.open(libraryPath: libraryPath);
    ctx.provide<BpmAnalyzerService>(serviceName, _RustBpmService(engine));
  }

  @override
  Future<void> dispose() async {}
}
