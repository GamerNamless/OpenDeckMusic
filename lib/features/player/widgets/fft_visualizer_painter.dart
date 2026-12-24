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
            style: tokens.fftStyle == FftVisualizerStyle.auraRing
                ? FftVisualizerStyle.bars
                : tokens.fftStyle,
          ),
        ),
      ),
    );
  }
}

/// Video-style (Bass Nation / THE Music KING) radial neon spectrum bars
/// bursting outward symmetrically around all 4 sides of the square/rounded
/// (or circular) album cover artwork in [FullPlayerScreen].
class CircularBeatAuraPainter extends CustomPainter {
  const CircularBeatAuraPainter({
    required this.bands,
    required this.primaryColor,
    required this.secondaryColor,
    required this.glowIntensity,
    required this.isPlaying,
    required this.coverSize,
    required this.coverShape,
    this.barCount = 72,
    this.sensitivity = 1.25,
  });

  final List<double> bands;
  final Color primaryColor;
  final Color secondaryColor;
  final double glowIntensity;
  final bool isPlaying;
  final double coverSize;
  final CoverArtShape coverShape;
  final int barCount;
  final double sensitivity;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final center = Offset(size.width / 2, size.height / 2);

    // Measure punchy bass energy for ambient halo & beat boost
    final count = bands.isEmpty ? 32 : bands.length;
    var bass = 0.0;
    if (bands.isNotEmpty) {
      final bassN = math.min(6, count);
      for (var i = 0; i < bassN; i++) {
        bass += bands[i].clamp(0.0, 1.0);
      }
      bass /= bassN;
    }

    final glowAlpha = ((isPlaying ? 0.28 : 0.08) + bass * 0.26) * glowIntensity;

    // 1. Ambient neon radial bass halo behind the cover
    if (glowAlpha > 0.01) {
      final haloRadius = (coverSize * 0.68) * (1.0 + bass * 0.16);
      final haloPaint = Paint()
        ..shader = RadialGradient(
          colors: [
            primaryColor.withValues(alpha: glowAlpha.clamp(0.0, 0.52)),
            secondaryColor.withValues(alpha: (glowAlpha * 0.5).clamp(0.0, 0.34)),
            Colors.transparent,
          ],
          stops: const [0.42, 0.74, 1.0],
        ).createShader(Rect.fromCircle(center: center, radius: haloRadius));
      canvas.drawCircle(center, haloRadius, haloPaint);
    }

    // 2. Compute evenly-spaced points + outward normals along the cover perimeter
    final half = (coverSize / 2) + 4.0 + bass * 3.0;
    final cornerR = switch (coverShape) {
      CoverArtShape.circle => half,
      CoverArtShape.square => 6.0,
      CoverArtShape.rounded => 20.0,
    }.clamp(2.0, half);

    final totalBars = barCount.clamp(36, 96);
    final maxBarLen = ((size.shortestSide - coverSize) / 2 - 4.0).clamp(24.0, 66.0);
    final minBarLen = isPlaying ? 5.5 : 3.0;

    final perimeterPoints = <({Offset pos, Offset normal})>[];
    if (coverShape == CoverArtShape.circle) {
      for (var i = 0; i < totalBars; i++) {
        final angle = (i / totalBars) * 2 * math.pi - math.pi / 2;
        final n = Offset(math.cos(angle), math.sin(angle));
        perimeterPoints.add((
          pos: Offset(center.dx + n.dx * half, center.dy + n.dy * half),
          normal: n,
        ));
      }
    } else {
      // Exact rounded-square perimeter sampling (4 straight sides + 4 corner arcs)
      final straight = math.max(0.0, 2.0 * (half - cornerR));
      final arc = 0.5 * math.pi * cornerR;
      final totalLen = 4.0 * straight + 4.0 * arc;

      for (var i = 0; i < totalBars; i++) {
        var d = (i / totalBars) * totalLen;
        Offset pos;
        Offset normal;

        // Helper for one side + corner (4 quadrants clockwise starting from top-left straight)
        final sideArc = straight + arc;
        final q = (d / sideArc).floor().clamp(0, 3);
        d -= q * sideArc;

        if (d <= straight) {
          final u = straight > 0 ? d / straight : 0.0;
          final span = half - cornerR;
          final coord = -span + u * 2.0 * span;
          switch (q) {
            case 0: // Top edge
              pos = Offset(center.dx + coord, center.dy - half);
              normal = const Offset(0, -1);
            case 1: // Right edge
              pos = Offset(center.dx + half, center.dy + coord);
              normal = const Offset(1, 0);
            case 2: // Bottom edge
              pos = Offset(center.dx - coord, center.dy + half);
              normal = const Offset(0, 1);
            default: // Left edge
              pos = Offset(center.dx - half, center.dy - coord);
              normal = const Offset(-1, 0);
          }
        } else {
          final arcFrac = arc > 0 ? (d - straight) / arc : 0.0;
          final baseAngle = switch (q) {
            0 => -math.pi / 2, // Top-right corner
            1 => 0.0, // Bottom-right corner
            2 => math.pi / 2, // Bottom-left corner
            _ => math.pi, // Top-left corner
          };
          final a = baseAngle + arcFrac * (math.pi / 2);
          normal = Offset(math.cos(a), math.sin(a));
          final cornerCenter = switch (q) {
            0 => Offset(center.dx + (half - cornerR), center.dy - (half - cornerR)),
            1 => Offset(center.dx + (half - cornerR), center.dy + (half - cornerR)),
            2 => Offset(center.dx - (half - cornerR), center.dy + (half - cornerR)),
            _ => Offset(center.dx - (half - cornerR), center.dy - (half - cornerR)),
          };
          pos = Offset(
            cornerCenter.dx + normal.dx * cornerR,
            cornerCenter.dy + normal.dy * cornerR,
          );
        }
        perimeterPoints.add((pos: pos, normal: normal));
      }
    }

    // 3. Draw sharp glowing beat spectrum bars jumping outward from all 4 sides!
    final glowBarPaint = Paint()
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;
    final coreBarPaint = Paint()
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;

    for (var i = 0; i < totalBars; i++) {
      final pt = perimeterPoints[i];
      // Symmetrical quarter-mirrored frequency mapping: bass punch in center of
      // every side, crisp treble ripples near corners (Bass Nation / Avee style!)
      final quarter = totalBars / 4.0;
      final localPos = (i % quarter) / quarter; // 0..1 along each side
      final distFromSideCenter = (localPos - 0.5).abs() * 2.0; // 0 at center, 1 at corner
      final bandIdx = (distFromSideCenter * (count - 1)).round().clamp(0, count - 1);
      final rawVal = bands.isNotEmpty
          ? (bands[bandIdx] * sensitivity).clamp(0.0, 1.0)
          : 0.0;
      // Exponential punch curve so beat kicks pop dramatically
      final energy = math.pow(rawVal, 1.15).toDouble();
      final barLen = minBarLen + energy * (maxBarLen - minBarLen);

      final tColor = (i / totalBars);
      final waveT = (math.sin(tColor * 2 * math.pi) * 0.5 + 0.5);
      final barColor = Color.lerp(primaryColor, secondaryColor, waveT)!;
      final tipColor = Color.lerp(barColor, Colors.white, energy * 0.42)!;

      final start = pt.pos;
      final end = Offset(
        start.dx + pt.normal.dx * barLen,
        start.dy + pt.normal.dy * barLen,
      );

      // Soft neon glow stroke behind active bars
      if (glowIntensity > 0.05 && energy > 0.06) {
        glowBarPaint
          ..color = barColor.withValues(
            alpha: (0.34 * energy * glowIntensity).clamp(0.0, 0.55),
          )
          ..strokeWidth = 7.5;
        canvas.drawLine(start, end, glowBarPaint);
      }

      // Crisp main spectrum bar with bright beat tip
      coreBarPaint
        ..shader = LinearGradient(
          colors: [barColor.withValues(alpha: 0.78), tipColor],
        ).createShader(Rect.fromPoints(start, end))
        ..strokeWidth = 3.4;
      canvas.drawLine(start, end, coreBarPaint);
    }
  }

  @override
  bool shouldRepaint(covariant CircularBeatAuraPainter oldDelegate) => true;
}

class CircularBeatAuraWidget extends StatelessWidget {
  const CircularBeatAuraWidget({
    super.key,
    required this.bands,
    required this.isPlaying,
    required this.size,
    this.coverSize = 212,
  });

  final List<double> bands;
  final bool isPlaying;
  final double size;
  final double coverSize;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return RepaintBoundary(
      child: SizedBox(
        width: size,
        height: size,
        child: CustomPaint(
          painter: CircularBeatAuraPainter(
            bands: bands,
            primaryColor: tokens.accent,
            secondaryColor: tokens.accentSecondary,
            glowIntensity: tokens.glowIntensity,
            isPlaying: isPlaying,
            coverSize: coverSize,
            coverShape: tokens.coverShape,
            barCount: (tokens.fftBarCount * 2).clamp(40, 96),
            sensitivity: tokens.fftSensitivity,
          ),
        ),
      ),
    );
  }
}
