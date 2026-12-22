import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';

/// Deterministic, 60 FPS [CustomPainter] rendering real-time FFT bands
/// computed by the Rust `rustfft` DSP plugin (`dsp:visualizer`).
class FftVisualizerPainter extends CustomPainter {
  const FftVisualizerPainter({
    required this.bands,
    required this.primaryColor,
    required this.secondaryColor,
    required this.trackColor,
    this.style = FftVisualizerStyle.bars,
  });

  final List<double> bands;
  final Color primaryColor;
  final Color secondaryColor;
  final Color trackColor;
  final FftVisualizerStyle style;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;

    final count = bands.isEmpty ? 32 : bands.length;
    final bassEnd = math.min(4, count);
    var bassEnergy = 0.0;
    if (bands.isNotEmpty) {
      for (var i = 0; i < bassEnd; i++) {
        bassEnergy += bands[i].clamp(0.0, 1.0);
      }
      bassEnergy /= bassEnd;
    }

    // Subtle bass-reactive radial pulse behind the bars.
    if (bassEnergy > 0.02) {
      final glowRadius = size.shortestSide * (0.42 + bassEnergy * 0.28);
      final glowPaint = Paint()
        ..shader = RadialGradient(
          colors: [
            primaryColor.withValues(alpha: 0.24 * bassEnergy),
            secondaryColor.withValues(alpha: 0.08 * bassEnergy),
            Colors.transparent,
          ],
        ).createShader(
          Rect.fromCircle(
            center: Offset(size.width * 0.5, size.height * 0.65),
            radius: glowRadius,
          ),
        );
      canvas.drawRect(Offset.zero & size, glowPaint);
    }

    const horizontalPadding = 8.0;
    final drawableWidth = math.max(1.0, size.width - horizontalPadding * 2);
    final slotWidth = drawableWidth / count;
    final barWidth = math.max(2.0, slotWidth * 0.62);
    final maxBarHeight = size.height * 0.86;
    final baselineY = size.height * 0.94;
    final minBarHeight = math.max(3.0, size.height * 0.04);

    final trackPaint = Paint()..color = trackColor.withValues(alpha: 0.35);

    for (var i = 0; i < count; i++) {
      final value = i < bands.length ? bands[i].clamp(0.0, 1.0) : 0.0;
      final t = count > 1 ? i / (count - 1) : 0.0;
      final barColor = Color.lerp(primaryColor, secondaryColor, t)!;

      final left = horizontalPadding + i * slotWidth + (slotWidth - barWidth) / 2;
      final barHeight = minBarHeight + (maxBarHeight - minBarHeight) * value;
      final radius = Radius.circular(barWidth * 0.5);

      if (style == FftVisualizerStyle.mirror) {
        final centerY = size.height * 0.5;
        final halfH = barHeight * 0.48;
        final mirrorRect = Rect.fromLTWH(
          left,
          centerY - halfH,
          barWidth,
          halfH * 2,
        );
        final barPaint = Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              barColor,
              barColor.withValues(alpha: 0.55),
              barColor,
            ],
          ).createShader(mirrorRect);
        canvas.drawRRect(RRect.fromRectAndRadius(mirrorRect, radius), barPaint);
        continue;
      }

      if (style == FftVisualizerStyle.dots) {
        final dotY = baselineY - barHeight;
        canvas.drawLine(
          Offset(left + barWidth / 2, baselineY),
          Offset(left + barWidth / 2, dotY + barWidth),
          Paint()
            ..color = barColor.withValues(alpha: 0.25)
            ..strokeWidth = math.max(1.5, barWidth * 0.35)
            ..strokeCap = StrokeCap.round,
        );
        canvas.drawCircle(
          Offset(left + barWidth / 2, dotY),
          math.max(2.2, barWidth * 0.52),
          Paint()..color = barColor,
        );
        continue;
      }

      // Default classic bars (pixel-identical to golden test)
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(
            left,
            baselineY - maxBarHeight,
            barWidth,
            maxBarHeight,
          ),
          radius,
        ),
        trackPaint,
      );

      final barRect = Rect.fromLTWH(
        left,
        baselineY - barHeight,
        barWidth,
        barHeight,
      );

      final barPaint = Paint()
        ..shader = LinearGradient(
          begin: Alignment.bottomCenter,
          end: Alignment.topCenter,
          colors: [
            barColor.withValues(alpha: 0.55),
            barColor,
          ],
        ).createShader(barRect);

      canvas.drawRRect(RRect.fromRectAndRadius(barRect, radius), barPaint);
    }
  }

  @override
  bool shouldRepaint(covariant FftVisualizerPainter oldDelegate) {
    if (oldDelegate.primaryColor != primaryColor ||
        oldDelegate.secondaryColor != secondaryColor ||
        oldDelegate.trackColor != trackColor ||
        oldDelegate.style != style ||
        oldDelegate.bands.length != bands.length) {
      return true;
    }
    for (var i = 0; i < bands.length; i++) {
      if ((oldDelegate.bands[i] - bands[i]).abs() > 0.002) {
        return true;
      }
    }
    return false;
  }
}

class FftVisualizerWidget extends StatelessWidget {
  const FftVisualizerWidget({
    super.key,
    required this.bands,
    this.height = 96,
  });

  final List<double> bands;
  final double height;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;

    return RepaintBoundary(
      child: SizedBox(
        width: double.infinity,
        height: height,
        child: CustomPaint(
          painter: FftVisualizerPainter(
            bands: bands,
            primaryColor: tokens.accent,
            secondaryColor: tokens.accentSecondary,
            trackColor: tokens.borderSubtle,
            style: tokens.fftStyle,
          ),
        ),
      ),
    );
  }
}
