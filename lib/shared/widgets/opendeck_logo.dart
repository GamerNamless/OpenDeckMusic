import 'package:material_ui/material_ui.dart';

/// Crisp vector renderer of the official OpenDeck Music 4-tile app icon.
class OpenDeckLogo extends StatelessWidget {
  const OpenDeckLogo({super.key, this.size = 30});

  final double size;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(painter: const _OpenDeckLogoPainter()),
    );
  }
}

class _OpenDeckLogoPainter extends CustomPainter {
  const _OpenDeckLogoPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.shortestSide / 64.0;
    canvas.save();
    canvas.scale(s, s);

    // Outer dark squircle container
    final bgRect = RRect.fromRectAndRadius(
      const Rect.fromLTWH(2, 2, 60, 60),
      const Radius.circular(14),
    );
    canvas.drawRRect(bgRect, Paint()..color = const Color(0xFF12141D));
    canvas.drawRRect(
      bgRect,
      Paint()
        ..color = const Color(0xFF2A2F42)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );

    final tilePaint = Paint()..color = const Color(0xFF1E2233);
    for (final rect in const [
      Rect.fromLTWH(10, 10, 20, 20),
      Rect.fromLTWH(34, 10, 20, 20),
      Rect.fromLTWH(10, 34, 20, 20),
      Rect.fromLTWH(34, 34, 20, 20),
    ]) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, const Radius.circular(5)),
        tilePaint,
      );
    }

    // Tile 1 (top-left): Play triangle with violet -> blue gradient
    final playGrad = const LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: [Color(0xFF8B5CF6), Color(0xFF3B82F6)],
    ).createShader(const Rect.fromLTWH(16, 14, 10, 12));
    final playPath = Path()
      ..moveTo(17.5, 15.2)
      ..lineTo(25.5, 20.0)
      ..lineTo(17.5, 24.8)
      ..close();
    canvas.drawPath(playPath, Paint()..shader = playGrad);
    canvas.drawPath(
      playPath,
      Paint()
        ..shader = playGrad
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0
        ..strokeJoin = StrokeJoin.round,
    );

    // Tile 2 (top-right): Sound wave bars with emerald -> cyan gradient
    final waveGrad = const LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: [Color(0xFF34D399), Color(0xFF06B6D4)],
    ).createShader(const Rect.fromLTWH(38, 14, 12, 12));
    final wavePaint = Paint()..shader = waveGrad;
    for (final rect in const [
      Rect.fromLTWH(38.5, 17, 2.6, 6),
      Rect.fromLTWH(42.7, 14, 2.6, 12),
      Rect.fromLTWH(46.9, 16, 2.6, 8),
    ]) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, const Radius.circular(1.3)),
        wavePaint,
      );
    }

    // Tile 3 (bottom-left): Dial / BPM knob
    canvas.drawCircle(
      const Offset(20, 44),
      6,
      Paint()..color = const Color(0xFF252A3D),
    );
    canvas.drawCircle(
      const Offset(20, 44),
      6,
      Paint()
        ..color = const Color(0xFF38BDF8)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6,
    );
    canvas.drawLine(
      const Offset(20, 44),
      const Offset(23.4, 40.6),
      Paint()
        ..color = const Color(0xFFE2E8F0)
        ..strokeWidth = 1.8
        ..strokeCap = StrokeCap.round,
    );

    // Tile 4 (bottom-right): Equalizer sliders
    final trackPaint = Paint()
      ..color = const Color(0xFF334155)
      ..strokeWidth = 2.0
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(const Offset(39, 40), const Offset(49, 40), trackPaint);
    canvas.drawLine(
      const Offset(39, 40),
      const Offset(45, 40),
      Paint()
        ..color = const Color(0xFFF472B6)
        ..strokeWidth = 2.0
        ..strokeCap = StrokeCap.round,
    );
    canvas.drawCircle(
      const Offset(45, 40),
      2.0,
      Paint()..color = const Color(0xFFF8FAFC),
    );

    canvas.drawLine(const Offset(39, 48), const Offset(49, 48), trackPaint);
    canvas.drawLine(
      const Offset(39, 48),
      const Offset(42, 48),
      Paint()
        ..color = const Color(0xFFA78BFA)
        ..strokeWidth = 2.0
        ..strokeCap = StrokeCap.round,
    );
    canvas.drawCircle(
      const Offset(42, 48),
      2.0,
      Paint()..color = const Color(0xFFF8FAFC),
    );

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
