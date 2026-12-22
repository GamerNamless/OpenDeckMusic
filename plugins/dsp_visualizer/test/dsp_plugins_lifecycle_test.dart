import 'dart:math' as math;
import 'dart:typed_data';

import 'package:opendeck_dsp_engine/audio_engine.dart';
import 'package:opendeck_kernel/kernel.dart';
import 'package:opendeck_plugin_dsp_bpm/dsp_bpm.dart';
import 'package:opendeck_plugin_dsp_visualizer/dsp_visualizer.dart';
import 'package:test/test.dart';

void main() {
  group('DSP plugins lifecycle and 60 FPS FFT throughput', () {
    test('mounts dsp:bpm and dsp:visualizer from YAML and frees native buffers on unmount',
        () async {
      final profile = ProfileLoader.parseYaml('''
name: dsp-test
plugins:
  - id: dsp:bpm
  - id: dsp:visualizer
    config:
      bandCount: 32
''');

      late DspVisualizerPlugin visualizerPlugin;
      final registry = PluginRegistry()
        ..register(DspBpmPlugin.pluginId, DspBpmPlugin.new)
        ..register(DspVisualizerPlugin.pluginId, () {
          visualizerPlugin = DspVisualizerPlugin();
          return visualizerPlugin;
        });

      final manager = PluginManager();
      final report = await manager.mountProfile(profile, registry, strict: true);
      expect(report.mountedIds, equals(['dsp:bpm', 'dsp:visualizer']));

      final bpmService = manager.rootContext.get<BpmAnalyzerService>(
        DspBpmPlugin.serviceName,
      );
      final visService = manager.rootContext.get<VisualizerDspService>(
        DspVisualizerPlugin.serviceName,
      );

      final tone = Float32List.fromList(
        List<double>.generate(
          2048,
          (i) => 0.6 * math.sin(2 * math.pi * 440 * i / 44100),
        ),
      );
      expect(bpmService.detectSilence(tone), isFalse);

      // Simulate 1 full second at 60 FPS through the pooled native FFT buffers.
      final sw = Stopwatch()..start();
      late Float32List lastFrame;
      for (var frame = 0; frame < 60; frame++) {
        lastFrame = visService.computeFft(tone, 44100);
      }
      sw.stop();

      expect(lastFrame.length, 32);
      expect(lastFrame.reduce(math.max), greaterThan(0.6));
      // 60 frames must easily complete well under 1 second (real-time 60 FPS budget).
      expect(sw.elapsedMilliseconds, lessThan(500));

      final pooled = visualizerPlugin.activeService!;
      expect(pooled.isDisposed, isFalse);

      // Unmount visualizer -> EffectScope frees native C buffers and removes service.
      await manager.unmount(DspVisualizerPlugin.pluginId);
      expect(pooled.isDisposed, isTrue);
      expect(manager.rootContext.has(DspVisualizerPlugin.serviceName), isFalse);
      expect(() => pooled.computeFft(tone, 44100), throwsStateError);

      await manager.disposeAll();
      expect(manager.rootContext.has(DspBpmPlugin.serviceName), isFalse);
    });
  });
}
