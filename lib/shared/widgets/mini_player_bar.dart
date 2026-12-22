import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/router/app_router.dart';
import '../../core/theme/app_theme.dart';
import '../../features/player/player_controller.dart';
import 'smooth_animations.dart';

/// Persistent bottom mini-player docked across all primary navigation tabs,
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

    final isUltraCompact = tokens.miniPlayerHeight <= 54;
    final artSize = isUltraCompact ? 34.0 : 38.0;

    Widget fallbackArt() => AnimatedContainer(
      duration: const Duration(milliseconds: 220),
      width: artSize,
      height: artSize,
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: playerState.isPlaying
              ? tokens.accent.withValues(alpha: 0.55)
              : tokens.borderSubtle,
        ),
      ),
      child: Icon(
        playerState.isPlaying
            ? Icons.equalizer_rounded
            : Icons.graphic_eq_rounded,
        color: tokens.accent,
        size: 19,
      ),
    );

    return Material(
      color: tokens.surfaceElevated,
      child: InkWell(
        key: const Key('mini-player-bar'),
        onTap: () => context.push(AppRoutes.player),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          height: tokens.miniPlayerHeight,
          decoration: BoxDecoration(
            border: Border(
              top: BorderSide(color: tokens.borderSubtle, width: 1),
            ),
          ),
          child: Column(
            children: [
              LinearProgressIndicator(
                value: playerState.isBuffering ? null : playerState.progress,
                minHeight: 2,
                backgroundColor: tokens.borderSubtle,
                valueColor: AlwaysStoppedAnimation<Color>(
                  playerState.errorMessage != null
                      ? Theme.of(context).colorScheme.error
                      : tokens.accent,
                ),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Row(
                    children: [
                      Hero(
                        tag: artworkHeroTag,
                        child: AnimatedSwitcher(
                          duration: const Duration(milliseconds: 240),
                          child: track?.coverUrl != null &&
                                  track!.coverUrl!.isNotEmpty
                              ? ClipRRect(
                                  key: ValueKey<String>(track.coverUrl!),
                                  borderRadius: BorderRadius.circular(8),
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
                      const SizedBox(width: 10),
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
                                    ?.copyWith(fontSize: 13),
                              ),
                              const SizedBox(height: 1),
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
                      if (MediaQuery.sizeOf(context).width >= 600 &&
                          track != null) ...[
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
                        IconButton(
                          tooltip: 'Предыдущий трек',
                          visualDensity: VisualDensity.compact,
                          onPressed: playerState.hasTrack
                              ? controller.skipPrevious
                              : null,
                          icon: Icon(
                            Icons.skip_previous_rounded,
                            size: 20,
                            color: playerState.hasTrack
                                ? tokens.textPrimary
                                : tokens.textSecondary,
                          ),
                        ),
                      ],
                      IconButton(
                        key: const Key('mini-player-play-pause'),
                        tooltip: playerState.isPlaying
                            ? 'Пауза'
                            : 'Воспроизвести',
                        visualDensity: VisualDensity.compact,
                        onPressed: playerState.hasTrack ||
                                playerState.queue.isNotEmpty
                            ? controller.togglePlayPause
                            : () => context.push(AppRoutes.player),
                        icon: playerState.isBuffering
                            ? SizedBox(
                                width: 17,
                                height: 17,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: tokens.accent,
                                ),
                              )
                            : AnimatedIconPop(
                                child: Icon(
                                  playerState.isPlaying
                                      ? Icons.pause_rounded
                                      : Icons.play_arrow_rounded,
                                  key: ValueKey<bool>(playerState.isPlaying),
                                  size: 22,
                                  color: tokens.textPrimary,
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
                          size: 20,
                          color: playerState.canSkipNext
                              ? tokens.textPrimary
                              : tokens.textSecondary,
                        ),
                      ),
                      if (MediaQuery.sizeOf(context).width >= 600)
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
            ],
          ),
        ),
      ),
    );
  }

  static String _sourceShortName(String source) => switch (source) {
    'yandex' => 'Яндекс',
    'youtube' => 'YouTube',
    'spotify' => 'Spotify',
    'local' => 'Локально',
    _ => source,
  };
}
