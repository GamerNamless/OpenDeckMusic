import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';
import '../../shared/widgets/mini_player_bar.dart';
import 'player_controller.dart';
import 'widgets/fft_visualizer_painter.dart';

/// Full-screen player bound live to [playerControllerProvider] with real-time
/// 60 FPS Rust FFT visualization rendered by [FftVisualizerWidget].
class FullPlayerScreen extends ConsumerWidget {
  const FullPlayerScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = context.tokens;
    final appearance = ref.watch(appearanceProvider);
    final state = ref.watch(playerControllerProvider);
    final controller = ref.read(playerControllerProvider.notifier);
    final track = state.currentTrack;

    final maxMs = state.duration.inMilliseconds > 0
        ? state.duration.inMilliseconds.toDouble()
        : 1.0;
    final currentMs = state.position.inMilliseconds
        .clamp(0, maxMs.round())
        .toDouble();

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          key: const Key('full-player-close'),
          tooltip: 'Свернуть плеер',
          onPressed: () => context.pop(),
          icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 30),
        ),
        title: const Text('Сейчас играет'),
        centerTitle: true,
        actions: [
          if (track != null) ...[
            if (state.isDownloadingCurrent)
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 12),
                child: SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              )
            else
              IconButton(
                key: const Key('full-player-download'),
                tooltip: track.localPath != null &&
                        File(track.localPath!).existsSync()
                    ? 'Доступно оффлайн'
                    : 'Скачать оффлайн (кэш + BPM)',
                onPressed: controller.downloadCurrentTrack,
                icon: Icon(
                  track.localPath != null && File(track.localPath!).existsSync()
                      ? Icons.offline_pin_rounded
                      : Icons.download_for_offline_outlined,
                  color: track.localPath != null &&
                          File(track.localPath!).existsSync()
                      ? tokens.accentSecondary
                      : tokens.textSecondary,
                ),
              ),
            IconButton(
              key: const Key('full-player-like'),
              tooltip: track.isLiked ? 'Убрать лайк' : 'Нравится',
              onPressed: controller.toggleCurrentLike,
              icon: Icon(
                track.isLiked
                    ? Icons.favorite_rounded
                    : Icons.favorite_border_rounded,
                color: track.isLiked ? tokens.accent : tokens.textSecondary,
              ),
            ),
          ],
        ],
      ),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Hero(
                    tag: MiniPlayerBar.artworkHeroTag,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(
                        maxWidth: 300,
                        maxHeight: 300,
                      ),
                      child: AspectRatio(
                        aspectRatio: 1,
                        child: Container(
                          padding: const EdgeInsets.all(18),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(28),
                            gradient: LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: [
                                tokens.surfaceElevated,
                                tokens.surface,
                              ],
                            ),
                            border: Border.all(color: tokens.borderSubtle),
                          ),
                          child: Column(
                            children: [
                              Expanded(
                                child: Center(
                                  child: Icon(
                                    state.isPlaying
                                        ? Icons.music_note_rounded
                                        : Icons.graphic_eq_rounded,
                                    size: 64,
                                    color: tokens.accent,
                                  ),
                                ),
                              ),
                              if (appearance.showFftVisualizer)
                                FftVisualizerWidget(
                                  key: const Key('full-player-fft'),
                                  bands: state.spectrum,
                                  height: 84,
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 24),
                  Text(
                    track?.title ?? 'Трек не выбран',
                    key: const Key('full-player-title'),
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    track?.artist ?? 'Откройте Очередь, чтобы запустить поток',
                    key: const Key('full-player-artist'),
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  if (track != null) ...[
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      children: [
                        Chip(
                          visualDensity: VisualDensity.compact,
                          label: Text(track.source.toUpperCase()),
                        ),
                        if (track.bpm != null && track.bpm! > 0)
                          Chip(
                            visualDensity: VisualDensity.compact,
                            label: Text('${track.bpm!.round()} BPM'),
                          ),
                      ],
                    ),
                  ],
                  if (state.errorMessage != null) ...[
                    const SizedBox(height: 12),
                    Text(
                      state.errorMessage!,
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                  Slider(
                    key: const Key('full-player-slider'),
                    value: currentMs,
                    max: maxMs,
                    onChanged: state.hasTrack
                        ? (val) => controller.seek(
                              Duration(milliseconds: val.round()),
                            )
                        : null,
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          _formatDuration(state.position),
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                        Text(
                          _formatDuration(state.duration),
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      IconButton(
                        key: const Key('full-player-prev'),
                        onPressed: state.hasTrack
                            ? controller.skipPrevious
                            : null,
                        iconSize: 32,
                        icon: const Icon(Icons.skip_previous_rounded),
                      ),
                      const SizedBox(width: 16),
                      FilledButton(
                        key: const Key('full-player-play-pause'),
                        onPressed: state.hasTrack || state.queue.isNotEmpty
                            ? controller.togglePlayPause
                            : null,
                        style: FilledButton.styleFrom(
                          shape: const CircleBorder(),
                          padding: const EdgeInsets.all(18),
                        ),
                        child: AnimatedSwitcher(
                          duration: const Duration(milliseconds: 180),
                          child: Icon(
                            state.isPlaying
                                ? Icons.pause_rounded
                                : Icons.play_arrow_rounded,
                            key: ValueKey<bool>(state.isPlaying),
                            size: 32,
                          ),
                        ),
                      ),
                      const SizedBox(width: 16),
                      IconButton(
                        key: const Key('full-player-next'),
                        onPressed: state.canSkipNext
                            ? controller.skipNext
                            : null,
                        iconSize: 32,
                        icon: const Icon(Icons.skip_next_rounded),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  static String _formatDuration(Duration d) {
    final totalSecs = d.inSeconds.clamp(0, 359999);
    final mins = totalSecs ~/ 60;
    final secs = totalSecs % 60;
    return '$mins:${secs.toString().padLeft(2, '0')}';
  }
}
