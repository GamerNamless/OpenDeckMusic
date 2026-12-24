import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/router/app_router.dart';
import '../../core/theme/app_theme.dart';
import '../../features/player/player_controller.dart';
import 'smooth_animations.dart';

/// Persistent mini-player docked across all primary navigation tabs,
/// bound live to [playerControllerProvider] with real album art & controls.
class MiniPlayerBar extends ConsumerWidget {
  const MiniPlayerBar({super.key});

  static const artworkHeroTag = 'player-artwork-hero';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = context.tokens;
    final playerState = ref.watch(playerControllerProvider);
    final controller = ref.read(playerControllerProvider.notifier);
    final track = playerState.currentTrack;
    final isFloating = tokens.miniPlayerStyle == MiniPlayerStyle.floating;
    final width = MediaQuery.sizeOf(context).width;
    final artSize = (tokens.miniPlayerHeight - 16).clamp(32.0, 46.0);
    final radius = isFloating ? 19.0 : 0.0;
    final progressColor = playerState.errorMessage != null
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
            tokens.accent.withValues(alpha: 0.24),
            tokens.accentSecondary.withValues(alpha: 0.10),
            tokens.surface,
          ],
        ),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: playerState.isPlaying
              ? tokens.accent.withValues(alpha: 0.55)
              : tokens.borderSubtle,
        ),
      ),
      child: Icon(
        playerState.isPlaying
            ? Icons.graphic_eq_rounded
            : Icons.music_note_rounded,
        color: tokens.accent,
        size: artSize * 0.48,
      ),
    );

    final bar = Material(
      color: Colors.transparent,
      child: InkWell(
        key: const Key('mini-player-bar'),
        borderRadius: BorderRadius.circular(radius),
        onTap: () => context.push(AppRoutes.player),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          height: tokens.miniPlayerHeight,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: isFloating && tokens.surfaceStyle != AppSurfaceStyle.solid
                ? tokens.surfaceGlass
                : tokens.surfaceElevated,
            borderRadius: BorderRadius.circular(radius),
            border: isFloating
                ? Border.all(
                    color: tokens.borderSubtle.withValues(
                      alpha: tokens.borderOpacity.clamp(0.0, 1.0),
                    ),
                  )
                : Border(top: BorderSide(color: tokens.borderSubtle, width: 1)),
            boxShadow: isFloating
                ? [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.34),
                      blurRadius: 24,
                      offset: const Offset(0, 8),
                    ),
                  ]
                : null,
          ),
          child: Column(
            children: [
              Expanded(
                child: Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: isFloating ? 10 : 12,
                  ),
                  child: Row(
                    children: [
                      Hero(
                        tag: artworkHeroTag,
                        child: AnimatedSwitcher(
                          duration: const Duration(milliseconds: 240),
                          child:
                              track?.coverUrl != null &&
                                  track!.coverUrl!.isNotEmpty
                              ? ClipRRect(
                                  key: ValueKey<String>(track.coverUrl!),
                                  borderRadius: BorderRadius.circular(12),
                                  child: SizedBox(
                                    width: artSize,
                                    height: artSize,
                                    child: Image.network(
                                      track.coverUrl!,
                                      fit: BoxFit.cover,
                                      errorBuilder: (_, _, _) => fallbackArt(),
                                    ),
                                  ),
                                )
                              : KeyedSubtree(
                                  key: ValueKey<String>(
                                    'fallback-${track?.key ?? 'none'}-${playerState.isPlaying}',
                                  ),
                                  child: fallbackArt(),
                                ),
                        ),
                      ),
                      const SizedBox(width: 11),
                      Expanded(
                        child: SmoothEntrance(
                          key: ValueKey<String>(
                            '${track?.key ?? 'idle'}-${playerState.errorMessage ?? ''}',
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
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w700,
                                      letterSpacing: -0.1,
                                    ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                playerState.errorMessage ??
                                    (track != null
                                        ? '${track.artist} • ${_sourceShortName(track.source)}'
                                        : 'Выберите трек на экране «Моя волна»'),
                                key: const Key('mini-player-subtitle'),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.bodySmall
                                    ?.copyWith(
                                      fontSize: 11.5,
                                      color: playerState.errorMessage != null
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
                        Text(
                          '${_formatDuration(playerState.position)} / ${_formatDuration(playerState.duration)}',
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(
                                fontSize: 10.5,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                        ),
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
                              size: 18,
                              color: track.isLiked
                                  ? tokens.accent
                                  : tokens.textSecondary,
                            ),
                          ),
                        ),
                      if (playerState.hasTrack || playerState.queue.isNotEmpty)
                        IconButton(
                          key: const Key('mini-player-prev'),
                          tooltip: 'Предыдущий трек',
                          visualDensity: VisualDensity.compact,
                          onPressed: playerState.hasTrack
                              ? controller.skipPrevious
                              : null,
                          icon: Icon(
                            Icons.skip_previous_rounded,
                            size: 22,
                            color: playerState.hasTrack
                                ? tokens.textPrimary
                                : tokens.textSecondary,
                          ),
                        ),
                      IconButton.filled(
                        key: const Key('mini-player-play-pause'),
                        tooltip: playerState.isPlaying
                            ? 'Пауза'
                            : 'Воспроизвести',
                        style: IconButton.styleFrom(
                          backgroundColor: tokens.accent,
                          foregroundColor: const Color(0xFF101114),
                          minimumSize: const Size(36, 36),
                          maximumSize: const Size(36, 36),
                          padding: EdgeInsets.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          shape: const CircleBorder(),
                        ),
                        onPressed:
                            playerState.hasTrack || playerState.queue.isNotEmpty
                            ? controller.togglePlayPause
                            : () => context.push(AppRoutes.player),
                        icon: playerState.isBuffering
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
                                  playerState.isPlaying
                                      ? Icons.pause_rounded
                                      : Icons.play_arrow_rounded,
                                  key: ValueKey<bool>(playerState.isPlaying),
                                  size: 22,
                                ),
                              ),
                      ),
                      IconButton(
                        key: const Key('mini-player-next'),
                        tooltip: 'Следующий трек',
                        visualDensity: VisualDensity.compact,
                        onPressed: playerState.canSkipNext
                            ? controller.skipNext
                            : null,
                        icon: Icon(
                          Icons.skip_next_rounded,
                          size: 22,
                          color: playerState.canSkipNext
                              ? tokens.textPrimary
                              : tokens.textSecondary,
                        ),
                      ),
                      if (width >= 600)
                        IconButton(
                          tooltip: playerState.isMuted
                              ? 'Включить звук'
                              : 'Без звука',
                          visualDensity: VisualDensity.compact,
                          onPressed: controller.toggleMute,
                          icon: AnimatedIconPop(
                            child: Icon(
                              playerState.isMuted || playerState.volume == 0
                                  ? Icons.volume_off_rounded
                                  : Icons.volume_up_rounded,
                              key: ValueKey<bool>(
                                playerState.isMuted || playerState.volume == 0,
                              ),
                              size: 18,
                              color: tokens.textSecondary,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              LinearProgressIndicator(
                value: playerState.isBuffering ? null : playerState.progress,
                minHeight: isFloating ? 2.5 : 2,
                backgroundColor: tokens.borderSubtle.withValues(alpha: 0.6),
                valueColor: AlwaysStoppedAnimation<Color>(progressColor),
              ),
            ],
          ),
        ),
      ),
    );

    if (!isFloating) return bar;
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 0, 10, 6),
      child: bar,
    );
  }

  static String _formatDuration(Duration d) {
    final seconds = d.inSeconds.clamp(0, 359999);
    return '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
  }

  static String _sourceShortName(String source) => switch (source) {
    'yandex' => 'Яндекс',
    'youtube' => 'YouTube',
    'spotify' => 'Spotify',
    'local' => 'Локально',
    _ => source,
  };
}
