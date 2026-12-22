import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:opendeck_dsp_engine/audio_engine.dart';
import 'package:test/test.dart';

Float32List _synthKickGroove(double bpm, int sampleRate, double seconds) {
  final total = (sampleRate * seconds).round();
  final pcm = Float32List(total);
  final beatSamples = sampleRate * 60.0 / bpm;

  var beat = 0;
  while (true) {
    final start = (beat * beatSamples).round();
    if (start >= total) break;
    final kickLen = math.min((0.11 * sampleRate).round(), total - start);
    for (var i = 0; i < kickLen; i++) {
      final t = i / sampleRate;
      final env = math.exp(-t * 28.0);
      final phase = 2 * math.pi * (55.0 * t + 65.0 * (1 - math.exp(-t * 20)) / 20);
      pcm[start + i] += (0.85 * env * math.sin(phase)).toDouble();
    }
    beat++;
  }
  return pcm;
}

void _writeWav16Mono(File file, int sampleRate, Float32List samples) {
  final dataBytes = samples.length * 2;
  final bytes = ByteData(44 + dataBytes);

  void writeAscii(int offset, String s) {
    for (var i = 0; i < s.length; i++) {
      bytes.setUint8(offset + i, s.codeUnitAt(i));
    }
  }

  writeAscii(0, 'RIFF');
  bytes.setUint32(4, 36 + dataBytes, Endian.little);
  writeAscii(8, 'WAVE');
  writeAscii(12, 'fmt ');
  bytes.setUint32(16, 16, Endian.little);
  bytes.setUint16(20, 1, Endian.little);
  bytes.setUint16(22, 1, Endian.little);
  bytes.setUint32(24, sampleRate, Endian.little);
  bytes.setUint32(28, sampleRate * 2, Endian.little);
  bytes.setUint16(32, 2, Endian.little);
  bytes.setUint16(34, 16, Endian.little);
  writeAscii(36, 'data');
  bytes.setUint32(40, dataBytes, Endian.little);

  for (var i = 0; i < samples.length; i++) {
    final clamped = samples[i].clamp(-1.0, 1.0);
    bytes.setInt16(44 + i * 2, (clamped * 32767).round(), Endian.little);
  }
  file.writeAsBytesSync(bytes.buffer.asUint8List());
}

void main() {
  group('RustAudioEngine FFI', () {
    late RustAudioEngine engine;

    setUpAll(() {
      engine = RustAudioEngine.open();
    });

    test('verifies C-ABI version', () {
      expect(engine.abiVersion, RustAudioEngine.expectedAbiVersion);
    });

    test('detectSilence distinguishes silence from audible sine wave', () {
      final silent = Float32List(2048);
      final tone = Float32List.fromList(
        List<double>.generate(
          2048,
          (i) => 0.4 * math.sin(2 * math.pi * 440 * i / 44100),
        ),
      );

      expect(engine.detectSilence(silent, thresholdDb: -50.0), isTrue);
      expect(engine.detectSilence(tone, thresholdDb: -50.0), isFalse);
    });

    test('computeRawFft and computeFftBands return accurate deterministic spectra',
        () {
      const sr = 44100;
      const n = 2048;
      const freq = 1000.0;
      final tone = Float32List.fromList(
        List<double>.generate(n, (i) => math.sin(2 * math.pi * freq * i / sr)),
      );

      final raw = engine.computeRawFft(tone, binCount: n ~/ 2);
      expect(raw.length, n ~/ 2);
      var peakBin = 0;
      var peakVal = -1.0;
      for (var i = 0; i < raw.length; i++) {
        if (raw[i] > peakVal) {
          peakVal = raw[i];
          peakBin = i;
        }
      }
      final expectedBin = (freq * n / sr).round();
      expect((peakBin - expectedBin).abs(), lessThanOrEqualTo(1));

      final bands = engine.computeFftBands(tone, sr, bandCount: 32);
      expect(bands.length, 32);
      expect(bands.every((v) => v.isFinite && v >= 0.0 && v <= 1.0), isTrue);
      expect(bands.reduce(math.max), greaterThan(0.7));
    });

    test('analyzeBpm estimates tempo across FFI within +-2 BPM', () {
      const sr = 44100;
      final groove = _synthKickGroove(124.0, sr, 12.0);
      final bpm = engine.analyzeBpm(groove, sr);
      expect((bpm - 124.0).abs(), lessThanOrEqualTo(2.0));
    });

    test('analyzeFileBpmAsync and computeFileFftAt decode real WAV via Symphonia',
        () async {
      const sr = 44100;
      final groove = _synthKickGroove(132.0, sr, 10.0);
      final tempDir = Directory.systemTemp.createTempSync('opendeck_ffi_');
      final wavFile = File('${tempDir.path}${Platform.pathSeparator}beat132.wav');
      addTearDown(() {
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      });
      _writeWav16Mono(wavFile, sr, groove);

      final bpm = await engine.analyzeFileBpmAsync(wavFile.path);
      expect((bpm - 132.0).abs(), lessThanOrEqualTo(2.0));

      final spectrum = engine.computeFileFftAt(wavFile.path, 500, bandCount: 24);
      expect(spectrum.length, 24);
      expect(spectrum.every((v) => v.isFinite && v >= 0.0 && v <= 1.0), isTrue);
    });
  });
}
