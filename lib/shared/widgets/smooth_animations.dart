import 'dart:ui' show ImageFilter;

import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';

/// Lightweight, FakeAsync-safe entrance animation (fade + gentle slide + micro-scale).
class SmoothEntrance extends StatelessWidget {
  const SmoothEntrance({
    super.key,
    required this.child,
    this.duration = const Duration(milliseconds: 260),
    this.slideY = 8.0,
    this.scaleBegin = 0.986,
    this.curve = Curves.easeOutCubic,
  });

  final Widget child;
  final Duration duration;
  final double slideY;
  final double scaleBegin;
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
        final t = value.clamp(0.0, 1.0);
        final scale = scaleBegin + (1.0 - scaleBegin) * t;
        return Opacity(
          opacity: t,
          child: Transform.translate(
            offset: Offset(0, slideY * (1.0 - t)),
            child: scaleBegin >= 0.999
                ? builtChild
                : Transform.scale(scale: scale, child: builtChild),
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

/// Apple Music + Samsung One UI frosted liquid glass container.
///
/// Renders a blurred translucent surface with a subtle top specular rim when
/// [DesignTokens.surfaceStyle] is [AppSurfaceStyle.glass], or clean solid /
/// outline treatments otherwise.
class FrostedGlassBox extends StatelessWidget {
  const FrostedGlassBox({
    super.key,
    required this.child,
    this.borderRadius = 24,
    this.padding,
    this.blurSigma = 18.0,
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
                tokens.borderSubtle.withValues(
                  alpha: tokens.borderOpacity.clamp(0.0, 1.0),
                ),
                Colors.white.withValues(alpha: 0.16),
                0.42,
              )!
            : tokens.borderSubtle.withValues(
                alpha: tokens.borderOpacity.clamp(0.0, 1.0),
              ));

    final content = Container(
      padding: padding,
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
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Colors.white.withValues(alpha: 0.055),
                  tokens.surfaceGlass,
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

    if (!isGlass || blurSigma <= 0) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(borderRadius),
        child: content,
      );
    }

    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(borderRadius),
        boxShadow: shadows,
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(borderRadius),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: blurSigma, sigmaY: blurSigma),
          child: Container(
            padding: padding,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Color.lerp(
                    tokens.surfaceGlass,
                    Colors.white.withValues(alpha: 0.09),
                    0.32,
                  )!,
                  tokens.surfaceGlass,
                ],
              ),
              borderRadius: BorderRadius.circular(borderRadius),
              border: Border.all(color: effectiveBorder, width: 1.0),
            ),
            child: child,
          ),
        ),
      ),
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

/// Apple / Samsung One UI segmented pill bar with a smoothly gliding indicator.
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
    final animMs = (280 * tokens.animationScale).round().clamp(0, 520);

    return FrostedGlassBox(
      borderRadius: borderRadius,
      blurSigma: 16,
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
                        boxShadow: [
                          BoxShadow(
                            color: tokens.accent.withValues(
                              alpha: (0.14 * tokens.glowIntensity).clamp(
                                0.0,
                                0.25,
                              ),
                            ),
                            blurRadius: 14,
                          ),
                        ],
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
                                      child: AnimatedDefaultTextStyle(
                                        duration: Duration(
                                          milliseconds: (180 *
                                                  tokens.animationScale)
                                              .round()
                                              .clamp(0, 320),
                                        ),
                                        style: TextStyle(
                                          color: i == safeIdx
                                              ? tokens.textPrimary
                                              : tokens.textSecondary,
                                          fontSize: 12,
                                          fontWeight: i == safeIdx
                                              ? FontWeight.w700
                                              : FontWeight.w500,
                                        ),
                                        child: Text(
                                          items[i].label,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 5),
                                    AnimatedContainer(
                                      duration: Duration(
                                        milliseconds: (200 *
                                                tokens.animationScale)
                                            .round()
                                            .clamp(0, 340),
                                      ),
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 6,
                                        vertical: 1.5,
                                      ),
                                      decoration: BoxDecoration(
                                        color: i == safeIdx
                                            ? tokens.accent.withValues(
                                                alpha: 0.24,
                                              )
                                            : tokens.surfaceElevated.withValues(
                                                alpha: 0.75,
                                              ),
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
    this.duration = const Duration(milliseconds: 260),
  });

  final bool visible;
  final Widget child;
  final Duration duration;

  @override
  Widget build(BuildContext context) {
    final scaledMs =
        (duration.inMilliseconds * context.tokens.animationScale)
            .round()
            .clamp(1, 900);
    final dur = Duration(milliseconds: scaledMs);
    return AnimatedSize(
      duration: dur,
      curve: Curves.easeOutCubic,
      alignment: Alignment.topCenter,
      child: AnimatedSwitcher(
        duration: dur,
        switchInCurve: Curves.easeOutCubic,
        switchOutCurve: Curves.easeInCubic,
        transitionBuilder: (widget, animation) {
          return FadeTransition(
            opacity: animation,
            child: ScaleTransition(
              scale: Tween<double>(begin: 0.97, end: 1.0).animate(animation),
              child: widget,
            ),
          );
        },
        child: visible ? child : const SizedBox.shrink(),
      ),
    );
  }
}
