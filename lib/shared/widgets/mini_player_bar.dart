import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/router/app_router.dart';
import '../../core/theme/app_theme.dart';
import '../../features/player/player_controller.dart';

/// Persistent bottom mini-player docked across all primary navigation tabs,
/// bound live to [playerControllerProvider].
class MiniPlayerBar extends ConsumerWidget {
  const MiniPlayerBar({super.key});

  static const artworkHeroTag = 'player-artwork-hero';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = context.tokens;
    final playerState = ref.watch(playerControllerProvider);
    final track = playerState.currentTrack;

    return Material(
      color: tokens.surfaceElevated,
      child: InkWell(
        key: const Key('mini-player-bar'),
        onTap: () => context.push(AppRoutes.player),
        child: Container(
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
                valueColor: AlwaysStoppedAnimation<Color>(tokens.accent),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Row(
                    children: [
                      Hero(
                        tag: artworkHeroTag,
                        child: Container(
                          width: 44,
                          height: 44,
                          decoration: BoxDecoration(
                            color: tokens.surface,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: tokens.borderSubtle),
                          ),
                          child: Icon(
                            playerState.isPlaying
                                ? Icons.equalizer_rounded
                                : Icons.graphic_eq_rounded,
                            color: tokens.accent,
                            size: 22,
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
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
                                  ?.copyWith(fontSize: 14),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              track != null
                                  ? '${track.artist} • ${_sourceShortName(track.source)}'
                                  : 'Откройте очередь или подключите сервисы',
                              key: const Key('mini-player-subtitle'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodySmall
                                  ?.copyWith(fontSize: 12),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        key: const Key('mini-player-play-pause'),
                        tooltip: playerState.isPlaying
                            ? 'Пауза'
                            : 'Воспроизвести',
                        onPressed: playerState.hasTrack ||
                                playerState.queue.isNotEmpty
                            ? () => ref
                                  .read(playerControllerProvider.notifier)
                                  .togglePlayPause()
                            : () => context.push(AppRoutes.player),
                        icon: AnimatedSwitcher(
                          duration: const Duration(milliseconds: 180),
                          child: Icon(
                            playerState.isPlaying
                                ? Icons.pause_rounded
                                : Icons.play_arrow_rounded,
                            key: ValueKey<bool>(playerState.isPlaying),
                            color: tokens.textPrimary,
                          ),
                        ),
                      ),
                      IconButton(
                        key: const Key('mini-player-next'),
                        tooltip: 'Следующий трек',
                        onPressed: playerState.canSkipNext
                            ? () => ref
                                  .read(playerControllerProvider.notifier)
                                  .skipNext()
                            : null,
                        icon: Icon(
                          Icons.skip_next_rounded,
                          color: playerState.canSkipNext
                              ? tokens.textPrimary
                              : tokens.textSecondary,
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
