import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';

/// Calm, static ambient backdrop shared by the responsive shell.
///
/// It deliberately does not animate: the glow stays behind content without
/// burning frames or battery while music is playing in the background.
class AppBackdrop extends ConsumerWidget {
  const AppBackdrop({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = context.tokens;
    final glow = tokens.glowIntensity.clamp(0.0, 1.8);
    final style = tokens.ambientGradient
        ? tokens.backgroundStyle
        : AppBackgroundStyle.solid;

    return ColoredBox(
      color: tokens.canvas,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (style != AppBackgroundStyle.solid)
            RepaintBoundary(
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: _baseGradient(tokens, style),
                  ),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      if (style == AppBackgroundStyle.aurora) ...[
                        _Orb(
                          center: const Alignment(-0.92, -1.02),
                          radius: 1.15,
                          color: tokens.accent.withValues(
                            alpha: (0.19 * glow).clamp(0.0, 0.32),
                          ),
                        ),
                        _Orb(
                          center: const Alignment(1.02, -0.58),
                          radius: 0.95,
                          color: tokens.accentSecondary.withValues(
                            alpha: (0.11 * glow).clamp(0.0, 0.2),
                          ),
                        ),
                        _Orb(
                          center: const Alignment(0.15, 1.12),
                          radius: 1.05,
                          color: tokens.accent.withValues(
                            alpha: (0.06 * glow).clamp(0.0, 0.12),
                          ),
                        ),
                      ],
                      if (style == AppBackgroundStyle.mesh) ...[
                        _Orb(
                          center: const Alignment(-1.02, -0.88),
                          radius: 1.25,
                          color: tokens.accent.withValues(
                            alpha: (0.30 * glow).clamp(0.0, 0.44),
                          ),
                        ),
                        _Orb(
                          center: const Alignment(1.06, -0.35),
                          radius: 1.15,
                          color: tokens.accentSecondary.withValues(
                            alpha: (0.24 * glow).clamp(0.0, 0.36),
                          ),
                        ),
                        _Orb(
                          center: const Alignment(-0.55, 0.92),
                          radius: 1.05,
                          color: Color.lerp(
                            tokens.accent,
                            const Color(0xFFEC4899),
                            0.35,
                          )!.withValues(alpha: (0.10 * glow).clamp(0.0, 0.18)),
                        ),
                        _Orb(
                          center: const Alignment(0.65, 1.08),
                          radius: 1.2,
                          color: Color.lerp(
                            tokens.accent,
                            tokens.accentSecondary,
                            0.55,
                          )!.withValues(alpha: (0.14 * glow).clamp(0.0, 0.24)),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          child,
        ],
      ),
    );
  }

  Gradient _baseGradient(DesignTokens tokens, AppBackgroundStyle style) {
    if (style == AppBackgroundStyle.mesh) {
      return LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          tokens.canvas,
          Color.lerp(tokens.canvas, tokens.surface, 0.34)!,
          Color.lerp(tokens.canvas, tokens.accent, 0.04)!,
        ],
      );
    }
    return LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [tokens.canvas, Color.lerp(tokens.canvas, tokens.surface, 0.48)!],
    );
  }
}

class _Orb extends StatelessWidget {
  const _Orb({required this.center, required this.radius, required this.color});

  final Alignment center;
  final double radius;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: RadialGradient(
          center: center,
          radius: radius,
          colors: [
            color,
            color.withValues(alpha: color.a * 0.36),
            color.withValues(alpha: 0.0),
          ],
          stops: const [0.0, 0.48, 1.0],
        ),
      ),
    );
  }
}
