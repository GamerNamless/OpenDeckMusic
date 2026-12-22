import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';

/// Lightweight, FakeAsync-safe entrance animation (fade + gentle upward slide).
class SmoothEntrance extends StatelessWidget {
  const SmoothEntrance({
    super.key,
    required this.child,
    this.duration = const Duration(milliseconds: 220),
    this.slideY = 8.0,
    this.curve = Curves.easeOutCubic,
  });

  final Widget child;
  final Duration duration;
  final double slideY;
  final Curve curve;

  @override
  Widget build(BuildContext context) {
    final animScale = context.tokens.animationScale;
    if (animScale <= 0.01) return child;
    final scaledMs = (duration.inMilliseconds * animScale).round().clamp(1, 1500);
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0.0, end: 1.0),
      duration: Duration(milliseconds: scaledMs),
      curve: curve,
      child: child,
      builder: (context, value, builtChild) {
        return Opacity(
          opacity: value.clamp(0.0, 1.0),
          child: Transform.translate(
            offset: Offset(0, slideY * (1.0 - value)),
            child: builtChild,
          ),
        );
      },
    );
  }
}

/// Interactive desktop/touch card surface with smooth hover border glow and
/// gentle scale/color transition.
class HoverLiftCard extends StatefulWidget {
  const HoverLiftCard({
    super.key,
    required this.child,
    this.onTap,
    this.selected = false,
    this.borderRadius = 12,
    this.padding,
    this.backgroundColor,
    this.hoverScale = 1.006,
  });

  final Widget child;
  final VoidCallback? onTap;
  final bool selected;
  final double borderRadius;
  final EdgeInsetsGeometry? padding;
  final Color? backgroundColor;
  final double hoverScale;

  @override
  State<HoverLiftCard> createState() => _HoverLiftCardState();
}

class _HoverLiftCardState extends State<HoverLiftCard> {
  bool _hovered = false;
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final radius = widget.borderRadius == 12 ? tokens.cardRadius : widget.borderRadius;
    final glow = tokens.glowIntensity;
    final animScale = tokens.animationScale;
    final bg = widget.backgroundColor ??
        (widget.selected
            ? tokens.surfaceElevated
            : _hovered
            ? Color.lerp(tokens.surface, tokens.surfaceElevated, 0.72)!
            : tokens.surface);
    final borderColor = widget.selected
        ? tokens.accent.withValues(alpha: (0.45 * glow).clamp(0.15, 0.9))
        : _hovered
        ? tokens.accent.withValues(alpha: (0.28 * glow).clamp(0.1, 0.8))
        : tokens.borderSubtle;
    final scale = animScale <= 0.01
        ? 1.0
        : _pressed
        ? 0.992
        : _hovered
        ? widget.hoverScale
        : 1.0;

    return MouseRegion(
      cursor: widget.onTap != null
          ? SystemMouseCursors.click
          : SystemMouseCursors.basic,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() {
        _hovered = false;
        _pressed = false;
      }),
      child: AnimatedScale(
        scale: scale,
        duration: Duration(milliseconds: (140 * animScale).round()),
        curve: Curves.easeOutCubic,
        child: AnimatedContainer(
          duration: Duration(milliseconds: (170 * animScale).round()),
          curve: Curves.easeOutCubic,
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(radius),
            border: Border.all(color: borderColor, width: 1),
            boxShadow: (_hovered || widget.selected) && glow > 0.05
                ? [
                    BoxShadow(
                      color: (widget.selected ? tokens.accent : Colors.black)
                          .withValues(
                            alpha: ((widget.selected ? 0.09 : 0.18) * glow)
                                .clamp(0.0, 0.45),
                          ),
                      blurRadius: 12 * glow,
                      offset: const Offset(0, 4),
                    ),
                  ]
                : const [],
          ),
          child: Material(
            color: Colors.transparent,
            borderRadius: BorderRadius.circular(radius),
            clipBehavior: Clip.antiAlias,
            child: widget.onTap != null
                ? InkWell(
                    onTap: widget.onTap,
                    onHighlightChanged: (h) {
                      if (mounted && _pressed != h) {
                        setState(() => _pressed = h);
                      }
                    },
                    borderRadius: BorderRadius.circular(radius),
                    child: widget.padding != null
                        ? Padding(padding: widget.padding!, child: widget.child)
                        : widget.child,
                  )
                : widget.padding != null
                ? Padding(padding: widget.padding!, child: widget.child)
                : widget.child,
          ),
        ),
      ),
    );
  }
}

/// Tactile scale + fade icon swap for play/pause, likes, mute, repeat, visibility.
class AnimatedIconPop extends StatelessWidget {
  const AnimatedIconPop({
    super.key,
    required this.child,
    this.duration = const Duration(milliseconds: 180),
  });

  final Widget child;
  final Duration duration;

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: duration,
      switchInCurve: Curves.easeOutBack,
      switchOutCurve: Curves.easeInCubic,
      transitionBuilder: (widget, animation) {
        return FadeTransition(
          opacity: animation,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.78, end: 1.0).animate(animation),
            child: widget,
          ),
        );
      },
      child: child,
    );
  }
}

/// Smooth animated expand/collapse wrapper for conditional banners and sliders.
class SmoothExpand extends StatelessWidget {
  const SmoothExpand({
    super.key,
    required this.visible,
    required this.child,
    this.duration = const Duration(milliseconds: 220),
  });

  final bool visible;
  final Widget child;
  final Duration duration;

  @override
  Widget build(BuildContext context) {
    return AnimatedSize(
      duration: duration,
      curve: Curves.easeOutCubic,
      alignment: Alignment.topCenter,
      child: AnimatedSwitcher(
        duration: duration,
        switchInCurve: Curves.easeOutCubic,
        switchOutCurve: Curves.easeInCubic,
        child: visible ? child : const SizedBox.shrink(),
      ),
    );
  }
}
