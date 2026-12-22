import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:opendeck_dsp_engine/audio_engine.dart';
import 'package:opendeck_music/core/theme/app_theme.dart';
import 'package:opendeck_music/features/player/widgets/fft_visualizer_painter.dart';

void main() {
  testWidgets(
    'Golden: deterministic Rust FFT spectrum renders deterministic CustomPainter frame',
    (WidgetTester tester) async {
      // Synthesize a deterministic multi-band chord + sub-bass PCM signal.
      const sampleRate = 44100;
      const samples = 2048;
      final pcm = Float32List(samples);
      for (var i = 0; i < samples; i++) {
        final t = i / sampleRate;
        pcm[i] =
            (0.65 * math.sin(2 * math.pi * 80.0 * t) +
                    0.45 * math.sin(2 * math.pi * 440.0 * t) +
                    0.35 * math.sin(2 * math.pi * 1760.0 * t) +
                    0.25 * math.sin(2 * math.pi * 6400.0 * t))
                .clamp(-1.0, 1.0);
      }

      // Compute exact bands via native Rust `rustfft` engine.
      final engine = RustAudioEngine.open();
      final bands = engine.computeFftBands(pcm, sampleRate, bandCount: 32);
      expect(bands.length, 32);
      expect(bands.reduce(math.max), greaterThan(0.6));

      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.build(AppThemeMode.dark),
          home: Scaffold(
            body: Center(
              child: RepaintBoundary(
                key: const Key('fft-golden-frame'),
                child: Container(
                  width: 360,
                  height: 140,
                  padding: const EdgeInsets.all(16),
                  color: DesignTokens.dark.surface,
                  child: FftVisualizerWidget(
                    bands: bands,
                    height: 108,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await expectLater(
        find.byKey(const Key('fft-golden-frame')),
        matchesGoldenFile('goldens/fft_visualizer_deterministic.png'),
      );
    },
  );
}
