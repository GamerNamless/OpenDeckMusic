import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/router/app_router.dart';
import '../../core/system/network_proxy_plugin.dart';
import '../../core/theme/app_theme.dart';
import '../../features/player/player_controller.dart';
import 'artwork_cache.dart';
import 'smooth_animations.dart';

/// Persistent mini-player docked across all primary navigation tabs.
/// Uses granular Riverpod `select` subscriptions so position ticks ONLY
/// repaint the tiny progress bar and wide-screen timecode label.
class MiniPlayerBar extends ConsumerWidget {
  const MiniPlayerBar({super.key});

  static const artworkHeroTag = 'player-artwork-hero';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = context.tokens;
    final view = ref.watch(
      playerControllerProvider.select(
        (s) => (
          track: s.currentTrack,
          isPlaying: s.isPlaying,
          isBuffering: s.isBuffering,
          hasTrack: s.hasTrack,
          hasQueue: s.queue.isNotEmpty,
          canSkipNext: s.canSkipNext,
          isMuted: s.isMuted,
          volume: s.volume,
          errorMessage: s.errorMessage,
        ),
      ),
    );
    final netPolicy = ref.watch(
      networkPolicyControllerProvider.select(
        (p) => (proxyUrl: p.proxyUrl, dataSaver: p.dataSaver),
      ),
    );
    final controller = ref.read(playerControllerProvider.notifier);
    final track = view.track;
    final isFloating = tokens.miniPlayerStyle == MiniPlayerStyle.floating;
    final width = MediaQuery.sizeOf(context).width;
    final artSize = (tokens.miniPlayerHeight - 16).clamp(34.0, 48.0);
    final radius = isFloating ? 22.0 : 0.0;
    final progressColor = view.errorMessage != null
        ? Theme.of(context).colorScheme.error
        : tokens.accent;

    Widget fallbackArt() => AnimatedContainer(
      duration: const Duration(milliseconds: 220),
      width: artSize,
      height: artSize,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            tokens.accent.withValues(alpha: 0.26),
            tokens.accentSecondary.withValues(alpha: 0.14),
            tokens.surface,
          ],
        ),
        borderRadius: BorderRadius.circular(13),
        border: Border.all(
          color: view.isPlaying
              ? tokens.accent.withValues(alpha: 0.55)
              : tokens.borderSubtle,
        ),
      ),
      child: Icon(
        view.isPlaying ? Icons.graphic_eq_rounded : Icons.music_note_rounded,
        color: tokens.accent,
        size: artSize * 0.48,
      ),
    );

    final innerContent = SizedBox(
      height: tokens.miniPlayerHeight,
      child: Column(
        children: [
          Expanded(
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: isFloating ? 12 : 14),
              child: Row(
                children: [
                  Hero(
                    tag: artworkHeroTag,
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 220),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(13),
                        boxShadow: view.isPlaying
                            ? [
                                BoxShadow(
                                  color: tokens.accent.withValues(alpha: 0.22),
                                  blurRadius: 12,
                                ),
                              ]
                            : null,
                      ),
                      child: AnimatedSwitcher(
                        duration: const Duration(milliseconds: 220),
                        child:
                            track?.coverUrl != null &&
                                track!.coverUrl!.isNotEmpty
                            ? ClipRRect(
                                key: ValueKey<String>(track.coverUrl!),
                                borderRadius: BorderRadius.circular(13),
                                child: SizedBox(
                                  width: artSize,
                                  height: artSize,
                                  child: CachedArtworkImage(
                                    url: track.coverUrl!,
                                    logicalSize: artSize,
                                    proxyUrl: netPolicy.proxyUrl,
                                    dataSaver: netPolicy.dataSaver,
                                    errorBuilder: (_, _, _) => fallbackArt(),
                                  ),
                                ),
                              )
                            : KeyedSubtree(
                                key: ValueKey<String>(
                                  'fallback-${track?.key ?? 'none'}-${view.isPlaying}',
                                ),
                                child: fallbackArt(),
                              ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: SmoothEntrance(
                      key: ValueKey<String>(
                        '${track?.key ?? 'idle'}-${view.errorMessage ?? ''}',
                      ),
                      duration: const Duration(milliseconds: 180),
                      slideY: 4.0,
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            track?.title ?? 'Плеер не активен',
                            key: const Key('mini-player-title'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.titleMedium
                                ?.copyWith(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: -0.2,
                                ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            view.errorMessage ??
                                (track != null
                                    ? '${track.artist} • ${_sourceShortName(track.source)}'
                                    : 'Выберите трек на экране «Моя волна»'),
                            key: const Key('mini-player-subtitle'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(
                                  fontSize: 11.5,
                                  color: view.errorMessage != null
                                      ? Theme.of(context).colorScheme.error
                                      : null,
                                ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (width >= 980 && track != null) ...[
                    const SizedBox(width: 8),
                    const _MiniPlayerTimeLabel(),
                  ],
                  if (width >= 600 && track != null)
                    IconButton(
                      tooltip: track.isLiked ? 'Убрать лайк' : 'Нравится',
                      visualDensity: VisualDensity.compact,
                      onPressed: controller.toggleCurrentLike,
                      icon: AnimatedIconPop(
                        child: Icon(
                          track.isLiked
                              ? Icons.favorite_rounded
                              : Icons.favorite_border_rounded,
                          key: ValueKey<bool>(track.isLiked),
                          size: 19,
                          color: track.isLiked
                              ? tokens.accent
                              : tokens.textSecondary,
                        ),
                      ),
                    ),
                  if (view.hasTrack || view.hasQueue)
                    IconButton(
                      key: const Key('mini-player-prev'),
                      tooltip: 'Предыдущий трек',
                      visualDensity: VisualDensity.compact,
                      onPressed: view.hasTrack ? controller.skipPrevious : null,
                      icon: Icon(
                        Icons.skip_previous_rounded,
                        size: 22,
                        color: view.hasTrack
                            ? tokens.textPrimary
                            : tokens.textSecondary,
                      ),
                    ),
                  IconButton.filled(
                    key: const Key('mini-player-play-pause'),
                    tooltip: view.isPlaying ? 'Пауза' : 'Воспроизвести',
                    style: IconButton.styleFrom(
                      backgroundColor: tokens.accent,
                      foregroundColor: const Color(0xFF101114),
                      minimumSize: const Size(38, 38),
                      maximumSize: const Size(38, 38),
                      padding: EdgeInsets.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      shape: const CircleBorder(),
                    ),
                    onPressed: view.hasTrack || view.hasQueue
                        ? controller.togglePlayPause
                        : () => context.push(AppRoutes.player),
                    icon: view.isBuffering
                        ? const SizedBox(
                            width: 17,
                            height: 17,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Color(0xFF101114),
                            ),
                          )
                        : AnimatedIconPop(
                            child: Icon(
                              view.isPlaying
                                  ? Icons.pause_rounded
                                  : Icons.play_arrow_rounded,
                              key: ValueKey<bool>(view.isPlaying),
                              size: 23,
                            ),
                          ),
                  ),
                  IconButton(
                    key: const Key('mini-player-next'),
                    tooltip: 'Следующий трек',
                    visualDensity: VisualDensity.compact,
                    onPressed: view.canSkipNext ? controller.skipNext : null,
                    icon: Icon(
                      Icons.skip_next_rounded,
                      size: 22,
                      color: view.canSkipNext
                          ? tokens.textPrimary
                          : tokens.textSecondary,
                    ),
                  ),
                  if (width >= 600)
                    IconButton(
                      tooltip: view.isMuted ? 'Включить звук' : 'Без звука',
                      visualDensity: VisualDensity.compact,
                      onPressed: controller.toggleMute,
                      icon: AnimatedIconPop(
                        child: Icon(
                          view.isMuted || view.volume == 0
                              ? Icons.volume_off_rounded
                              : Icons.volume_up_rounded,
                          key: ValueKey<bool>(view.isMuted || view.volume == 0),
                          size: 18,
                          color: tokens.textSecondary,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          _MiniPlayerProgressBar(
            height: isFloating ? 2.5 : 2,
            color: progressColor,
            backgroundColor: tokens.borderSubtle.withValues(alpha: 0.45),
          ),
        ],
      ),
    );

    final bar = Material(
      color: Colors.transparent,
      child: InkWell(
        key: const Key('mini-player-bar'),
        borderRadius: BorderRadius.circular(radius),
        onTap: () => context.push(AppRoutes.player),
        child: isFloating
            ? FrostedGlassBox(
                borderRadius: radius,
                shadows: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.36),
                    blurRadius: 28,
                    offset: const Offset(0, 10),
                  ),
                ],
                child: innerContent,
              )
            : Container(
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(
                  color: tokens.surfaceElevated,
                  border: Border(
                    top: BorderSide(color: tokens.borderSubtle, width: 1),
                  ),
                ),
                child: innerContent,
              ),
      ),
    );

    if (!isFloating) return bar;
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 0, 10, 6),
      child: bar,
    );
  }

  static String _sourceShortName(String source) => switch (source) {
    'yandex' => 'Яндекс',
    'youtube' => 'YouTube',
    'spotify' => 'Spotify',
    'local' => 'Локально',
    'radio' => 'Радио',
    _ => source,
  };
}

class _MiniPlayerTimeLabel extends ConsumerWidget {
  const _MiniPlayerTimeLabel();

  static String _format(Duration d) {
    final seconds = d.inSeconds.clamp(0, 359999);
    return '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pair = ref.watch(
      playerControllerProvider.select((s) => (s.position, s.duration)),
    );
    return Text(
      '${_format(pair.$1)} / ${_format(pair.$2)}',
      style: Theme.of(context).textTheme.bodySmall?.copyWith(
        fontSize: 11,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    );
  }
}

class _MiniPlayerProgressBar extends ConsumerWidget {
  const _MiniPlayerProgressBar({
    required this.height,
    required this.color,
    required this.backgroundColor,
  });

  final double height;
  final Color color;
  final Color backgroundColor;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final progress = ref.watch(
      playerControllerProvider.select((s) => (s.isBuffering, s.progress)),
    );
    return RepaintBoundary(
      child: LinearProgressIndicator(
        value: progress.$1 ? null : progress.$2,
        minHeight: height,
        backgroundColor: backgroundColor,
        valueColor: AlwaysStoppedAnimation<Color>(color),
      ),
    );
  }
}
