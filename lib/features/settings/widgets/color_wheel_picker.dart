import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';

/// Opens a circular HSV Color Wheel picker dialog (no 3-bar RGB sliders!)
/// with brightness slider, HEX input, and quick dark/accent swatches.
Future<Color?> showColorWheelDialog({
  required BuildContext context,
  required String title,
  required Color initial,
}) {
  return showDialog<Color?>(
    context: context,
    builder: (_) => _ColorWheelDialog(title: title, initial: initial),
  );
}

class _ColorWheelDialog extends StatefulWidget {
  const _ColorWheelDialog({required this.title, required this.initial});

  final String title;
  final Color initial;

  @override
  State<_ColorWheelDialog> createState() => _ColorWheelDialogState();
}

class _ColorWheelDialogState extends State<_ColorWheelDialog> {
  late HSVColor _hsv;
  late final TextEditingController _hexCtrl;

  static const _swatches = <Color>[
    Color(0xFF8B5CF6),
    Color(0xFF3B82F6),
    Color(0xFF06B6D4),
    Color(0xFF1ED760),
    Color(0xFFFFD646),
    Color(0xFFFF9F43),
    Color(0xFFFF5A6E),
    Color(0xFFF472B6),
    Color(0xFF0E0F12),
    Color(0xFF16181D),
    Color(0xFF1F222A),
    Color(0xFF282C36),
    Color(0xFF9BA1AE),
    Color(0xFFF5F6F8),
  ];

  @override
  void initState() {
    super.initState();
    _hsv = HSVColor.fromColor(widget.initial);
    _hexCtrl = TextEditingController(text: colorToHex(widget.initial));
  }

  @override
  void dispose() {
    _hexCtrl.dispose();
    super.dispose();
  }

  void _updateHsv(HSVColor next, {bool updateHex = true}) {
    setState(() {
      _hsv = next;
      if (updateHex) {
        _hexCtrl.text = colorToHex(next.toColor());
      }
    });
  }

  void _handleWheelTouch(Offset localPos, double diameter) {
    final radius = diameter / 2;
    final dx = localPos.dx - radius;
    final dy = localPos.dy - radius;
    final dist = math.sqrt(dx * dx + dy * dy);
    final sat = (dist / radius).clamp(0.0, 1.0);
    var angleDeg = math.atan2(dy, dx) * 180.0 / math.pi;
    if (angleDeg < 0) angleDeg += 360.0;
    _updateHsv(_hsv.withHue(angleDeg).withSaturation(sat));
  }

  @override
  Widget build(BuildContext context) {
    final current = _hsv.toColor();
    final fullBrightnessColor = _hsv.withValue(1.0).toColor();
    const wheelSize = 220.0;

    return AlertDialog(
      title: Text(widget.title),
      content: SizedBox(
        width: 340,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Live preview + HEX field
              Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: current,
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.35),
                        width: 1.5,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextField(
                      controller: _hexCtrl,
                      decoration: const InputDecoration(
                        labelText: 'HEX-код (#RRGGBB)',
                        isDense: true,
                        border: OutlineInputBorder(),
                      ),
                      onChanged: (v) {
                        final parsed = tryParseHexColor(v);
                        if (parsed != null) {
                          _updateHsv(
                            HSVColor.fromColor(parsed),
                            updateHex: false,
                          );
                        }
                      },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),

              // Circular HSV Color Wheel
              Center(
                child: GestureDetector(
                  key: const Key('color-wheel-surface'),
                  onPanStart: (d) => _handleWheelTouch(d.localPosition, wheelSize),
                  onPanUpdate: (d) => _handleWheelTouch(d.localPosition, wheelSize),
                  onTapDown: (d) => _handleWheelTouch(d.localPosition, wheelSize),
                  child: SizedBox(
                    width: wheelSize,
                    height: wheelSize,
                    child: CustomPaint(
                      painter: _HsvWheelPainter(hsv: _hsv),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 14),

              // Brightness / Value gradient bar
              Row(
                children: [
                  const Icon(Icons.brightness_6_rounded, size: 18),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Container(
                      height: 28,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(999),
                        gradient: LinearGradient(
                          colors: [Colors.black, fullBrightnessColor],
                        ),
                        border: Border.all(color: Colors.white24),
                      ),
                      child: SliderTheme(
                        data: SliderTheme.of(context).copyWith(
                          trackHeight: 4,
                          activeTrackColor: Colors.transparent,
                          inactiveTrackColor: Colors.transparent,
                          thumbColor: Colors.white,
                          overlayColor: Colors.white24,
                        ),
                        child: Slider(
                          key: const Key('color-wheel-brightness'),
                          value: _hsv.value,
                          min: 0.0,
                          max: 1.0,
                          onChanged: (v) => _updateHsv(_hsv.withValue(v)),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),

              // Quick swatches
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final s in _swatches)
                    GestureDetector(
                      onTap: () => _updateHsv(HSVColor.fromColor(s)),
                      child: Container(
                        width: 26,
                        height: 26,
                        decoration: BoxDecoration(
                          color: s,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: current == s
                                ? Colors.white
                                : Colors.white.withValues(alpha: 0.28),
                            width: current == s ? 2.2 : 1,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(null),
          child: const Text('Отмена'),
        ),
        FilledButton(
          key: const Key('color-wheel-confirm'),
          onPressed: () => Navigator.of(context).pop(current),
          child: const Text('Выбрать'),
        ),
      ],
    );
  }
}

class _HsvWheelPainter extends CustomPainter {
  const _HsvWheelPainter({required this.hsv});

  final HSVColor hsv;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.shortestSide / 2;
    final rect = Rect.fromCircle(center: center, radius: radius);

    // 1. Hue sweep gradient (0° at +X, matching atan2)
    final hueShader = const SweepGradient(
      colors: [
        Color(0xFFFF0000),
        Color(0xFFFFFF00),
        Color(0xFF00FF00),
        Color(0xFF00FFFF),
        Color(0xFF0000FF),
        Color(0xFFFF00FF),
        Color(0xFFFF0000),
      ],
    ).createShader(rect);
    canvas.drawCircle(center, radius, Paint()..shader = hueShader);

    // 2. White-to-transparent radial saturation overlay
    final satShader = const RadialGradient(
      colors: [Colors.white, Color(0x00FFFFFF)],
    ).createShader(rect);
    canvas.drawCircle(center, radius, Paint()..shader = satShader);

    // 3. Value/brightness dimming overlay so the wheel reflects current brightness
    if (hsv.value < 0.99) {
      canvas.drawCircle(
        center,
        radius,
        Paint()..color = Colors.black.withValues(alpha: 1.0 - hsv.value),
      );
    }

    // 4. Subtle outer ring border
    canvas.drawCircle(
      center,
      radius - 0.5,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4
        ..color = Colors.white.withValues(alpha: 0.25),
    );

    // 5. Selector thumb at (hue, saturation)
    final rad = hsv.hue * math.pi / 180.0;
    final thumbPos = Offset(
      center.dx + math.cos(rad) * hsv.saturation * radius,
      center.dy + math.sin(rad) * hsv.saturation * radius,
    );
    canvas.drawCircle(
      thumbPos,
      9,
      Paint()..color = hsv.toColor(),
    );
    canvas.drawCircle(
      thumbPos,
      9,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.4
        ..color = Colors.white,
    );
  }

  @override
  bool shouldRepaint(covariant _HsvWheelPainter oldDelegate) =>
      oldDelegate.hsv != hsv;
}
