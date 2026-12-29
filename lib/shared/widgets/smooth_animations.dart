import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';

/// Lightweight, 120 FPS-safe entrance animation using composited [FadeTransition]
/// and [SlideTransition] (zero `Opacity` saveLayer allocations, zero child rebuilds).
class SmoothEntrance extends StatefulWidget {
  const SmoothEntrance({
    super.key,
    required this.child,
    this.duration = const Duration(milliseconds: 190),
    this.slideY = 6.0,
    this.scaleBegin = 1.0,
    this.curve = Curves.easeOutCubic,
  });

  final Widget child;
  final Duration duration;
  final double slideY;
  final double scaleBegin;
  final Curve curve;

  @override
  State<SmoothEntrance> createState() => _SmoothEntranceState();
}

class _SmoothEntranceState extends State<SmoothEntrance>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late CurvedAnimation _curved;
  late Animation<Offset> _slide;
  double _lastScale = 1.0;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(vsync: this, duration: widget.duration);
    _curved = CurvedAnimation(parent: _controller, curve: widget.curve);
    _slide = Tween<Offset>(
      begin: Offset(0, widget.slideY / 240.0),
      end: Offset.zero,
    ).animate(_curved);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scale = context.tokens.animationScale;
    if (_controller.status == AnimationStatus.dismissed) {
      if (scale <= 0.01) {
        _controller.value = 1.0;
      } else {
        _controller.duration = Duration(
          milliseconds: (widget.duration.inMilliseconds * scale)
              .round()
              .clamp(1, 900),
        );
        _controller.forward();
      }
      _lastScale = scale;
    } else if ((scale - _lastScale).abs() > 0.01) {
      _lastScale = scale;
      _controller.duration = Duration(
        milliseconds: (widget.duration.inMilliseconds * scale)
            .round()
            .clamp(1, 900),
      );
    }
  }

  @override
  void dispose() {
    _curved.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (context.tokens.animationScale <= 0.01) return widget.child;
    return RepaintBoundary(
      child: FadeTransition(
        opacity: _curved,
        child: widget.slideY == 0
            ? widget.child
            : SlideTransition(position: _slide, child: widget.child),
      ),
    );
  }
}

/// Interactive desktop/touch card surface with fast color & border transition.
class HoverLiftCard extends StatefulWidget {
  const HoverLiftCard({
    super.key,
    required this.child,
    this.onTap,
    this.selected = false,
    this.borderRadius = 12,
    this.padding,
    this.backgroundColor,
    this.hoverScale = 1.0,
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

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final radius =
        widget.borderRadius == 12 ? tokens.cardRadius : widget.borderRadius;
    final glow = tokens.glowIntensity;
    final animMs = (140 * tokens.animationScale).round().clamp(0, 260);
    final bg =
        widget.backgroundColor ??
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

    return MouseRegion(
      cursor: widget.onTap != null
          ? SystemMouseCursors.click
          : SystemMouseCursors.basic,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: AnimatedContainer(
        duration: Duration(milliseconds: animMs),
        curve: Curves.easeOutCubic,
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(radius),
          border: Border.all(color: borderColor, width: 1),
          boxShadow: (widget.selected && glow > 0.2)
              ? [
                  BoxShadow(
                    color: tokens.accent.withValues(
                      alpha: (0.18 * glow).clamp(0.0, 0.28),
                    ),
                    blurRadius: 18,
                    spreadRadius: 0,
                  ),
                ]
              : _hovered && glow > 0.2
              ? [
                  BoxShadow(
                    color: tokens.accent.withValues(
                      alpha: (0.10 * glow).clamp(0.0, 0.16),
                    ),
                    blurRadius: 14,
                    spreadRadius: 0,
                  ),
                ]
              : null,
        ),
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(radius),
          clipBehavior: Clip.antiAlias,
          child: widget.onTap != null
              ? InkWell(
                  onTap: widget.onTap,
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
    );
  }
}

/// Tactile scale + fade icon swap for play/pause, likes, mute, repeat, visibility.
class AnimatedIconPop extends StatelessWidget {
  const AnimatedIconPop({
    super.key,
    required this.child,
    this.duration = const Duration(milliseconds: 150),
  });

  final Widget child;
  final Duration duration;

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: duration,
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      transitionBuilder: (widget, animation) {
        return FadeTransition(
          opacity: animation,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.85, end: 1.0).animate(animation),
            child: widget,
          ),
        );
      },
      child: child,
    );
  }
}

/// Zero-blur high-FPS specular glass surface (Apple / Samsung One UI aesthetic)
/// avoiding expensive `BackdropFilter` offscreen render passes during scroll & animations.
class FrostedGlassBox extends StatelessWidget {
  const FrostedGlassBox({
    super.key,
    required this.child,
    this.borderRadius = 24,
    this.padding,
    this.blurSigma = 0.0,
    this.borderColor,
    this.backgroundColor,
    this.shadows,
  });

  final Widget child;
  final double borderRadius;
  final EdgeInsetsGeometry? padding;
  final double blurSigma;
  final Color? borderColor;
  final Color? backgroundColor;
  final List<BoxShadow>? shadows;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final isGlass = tokens.surfaceStyle == AppSurfaceStyle.glass;
    final isOutline = tokens.surfaceStyle == AppSurfaceStyle.outline;
    final effectiveBorder =
        borderColor ??
        (isGlass
            ? Color.lerp(
                Color.lerp(
                  tokens.borderSubtle,
                  tokens.accent,
                  0.16,
                )!.withValues(
                  alpha: tokens.borderOpacity.clamp(0.0, 1.0),
                ),
                Colors.white.withValues(alpha: 0.18),
                0.38,
              )!
            : tokens.borderSubtle.withValues(
                alpha: tokens.borderOpacity.clamp(0.0, 1.0),
              ));

    return Container(
      padding: padding,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color:
            backgroundColor ??
            switch (tokens.surfaceStyle) {
              AppSurfaceStyle.solid => tokens.surface,
              AppSurfaceStyle.glass => tokens.surfaceGlass,
              AppSurfaceStyle.outline => tokens.surface.withValues(alpha: 0.42),
            },
        gradient: isGlass && backgroundColor == null
            ? LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  Color.lerp(
                    tokens.surfaceElevated,
                    Colors.white.withValues(alpha: 0.12),
                    0.26,
                  )!.withValues(alpha: tokens.glassOpacity.clamp(0.55, 0.96)),
                  Color.lerp(
                    tokens.surfaceGlass,
                    tokens.accent.withValues(alpha: 0.04),
                    0.35,
                  )!,
                ],
              )
            : null,
        borderRadius: BorderRadius.circular(borderRadius),
        border: Border.all(
          color: effectiveBorder,
          width: isOutline ? 1.2 : 1.0,
        ),
        boxShadow: shadows,
      ),
      child: child,
    );
  }
}

/// Descriptor for one segment in [AnimatedSlidingTabs].
class SlidingTabItem {
  const SlidingTabItem({
    this.key,
    required this.icon,
    required this.label,
    required this.badgeText,
  });

  final Key? key;
  final IconData icon;
  final String label;
  final String badgeText;
}

/// Apple / Samsung One UI segmented pill bar with GPU-composited sliding indicator.
class AnimatedSlidingTabs extends StatelessWidget {
  const AnimatedSlidingTabs({
    super.key,
    required this.items,
    required this.selectedIndex,
    required this.onSelected,
    this.height = 42,
    this.borderRadius = 999,
  });

  final List<SlidingTabItem> items;
  final int selectedIndex;
  final ValueChanged<int> onSelected;
  final double height;
  final double borderRadius;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final safeIdx = selectedIndex.clamp(0, items.isEmpty ? 0 : items.length - 1);
    final animMs = (220 * tokens.animationScale).round().clamp(0, 420);

    return FrostedGlassBox(
      borderRadius: borderRadius,
      padding: const EdgeInsets.all(4),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final count = items.length;
          final slotWidth = count > 0 ? constraints.maxWidth / count : 0.0;
          final innerRadius = borderRadius >= 900
              ? 999.0
              : (borderRadius - 4).clamp(6.0, 999.0);
          return SizedBox(
            height: height,
            child: Stack(
              children: [
                if (count > 0)
                  AnimatedPositioned(
                    duration: Duration(milliseconds: animMs),
                    curve: Curves.easeOutCubic,
                    left: slotWidth * safeIdx,
                    top: 0,
                    bottom: 0,
                    width: slotWidth,
                    child: RepaintBoundary(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [
                              tokens.accent.withValues(alpha: 0.24),
                              tokens.accent.withValues(alpha: 0.12),
                            ],
                          ),
                          borderRadius: BorderRadius.circular(innerRadius),
                          border: Border.all(
                            color: tokens.accent.withValues(alpha: 0.45),
                          ),
                        ),
                      ),
                    ),
                  ),
                Row(
                  children: [
                    for (var i = 0; i < count; i++)
                      Expanded(
                        child: Material(
                          color: Colors.transparent,
                          child: InkWell(
                            key: items[i].key,
                            borderRadius: BorderRadius.circular(innerRadius),
                            onTap: () => onSelected(i),
                            child: Center(
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                ),
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Icon(
                                      items[i].icon,
                                      size: 16,
                                      color: i == safeIdx
                                          ? tokens.accent
                                          : tokens.textSecondary,
                                    ),
                                    const SizedBox(width: 6),
                                    Flexible(
                                      child: Text(
                                        items[i].label,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: i == safeIdx
                                              ? tokens.textPrimary
                                              : tokens.textSecondary,
                                          fontSize: 12,
                                          fontWeight: i == safeIdx
                                              ? FontWeight.w700
                                              : FontWeight.w500,
                                        ),
                                      ),
                                    ),
                                    if (items[i].badgeText.trim().isNotEmpty) ...[
                                      const SizedBox(width: 5),
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 6,
                                          vertical: 1.5,
                                        ),
                                        decoration: BoxDecoration(
                                          color: i == safeIdx
                                              ? tokens.accent.withValues(
                                                  alpha: 0.24,
                                                )
                                              : tokens.surfaceElevated
                                                    .withValues(alpha: 0.75),
                                          borderRadius: BorderRadius.circular(
                                            999,
                                          ),
                                        ),
                                        child: Text(
                                          items[i].badgeText,
                                          style: TextStyle(
                                            fontSize: 9.5,
                                            height: 1.25,
                                            fontWeight: FontWeight.w700,
                                            color: i == safeIdx
                                                ? tokens.accent
                                                : tokens.textSecondary,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// Smooth animated expand/collapse wrapper for conditional banners and sliders.
class SmoothExpand extends StatelessWidget {
  const SmoothExpand({
    super.key,
    required this.visible,
    required this.child,
    this.duration = const Duration(milliseconds: 200),
  });

  final bool visible;
  final Widget child;
  final Duration duration;

  @override
  Widget build(BuildContext context) {
    final scaledMs =
        (duration.inMilliseconds * context.tokens.animationScale)
            .round()
            .clamp(1, 700);
    final dur = Duration(milliseconds: scaledMs);
    return AnimatedSize(
      duration: dur,
      curve: Curves.easeOutCubic,
      alignment: Alignment.topCenter,
      child: AnimatedSwitcher(
        duration: dur,
        switchInCurve: Curves.easeOutCubic,
        switchOutCurve: Curves.easeInCubic,
        child: visible ? child : const SizedBox.shrink(),
      ),
    );
  }
}
