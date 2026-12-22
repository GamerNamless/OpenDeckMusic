import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';
import '../../shared/widgets/mini_player_bar.dart';
import '../../shared/widgets/smooth_animations.dart';
import '../wave/playlist_dialogs.dart';
import 'player_controller.dart';
import 'widgets/fft_visualizer_painter.dart';

/// Full-screen player bound live to [playerControllerProvider] with real album
/// cover art, 60 FPS Rust FFT visualization, volume, shuffle/repeat, and queue sheet.
class FullPlayerScreen extends ConsumerStatefulWidget {
  const FullPlayerScreen({super.key});

  @override
  ConsumerState<FullPlayerScreen> createState() => _FullPlayerScreenState();
}

class _FullPlayerScreenState extends ConsumerState<FullPlayerScreen> {
  double? _draggingSeekMs;

  void _showQueueSheet(BuildContext context, PlayerUiState state) {
    final tokens = context.tokens;
    final controller = ref.read(playerControllerProvider.notifier);

    showModalBottomSheet<void>(
      context: context,
      backgroundColor: tokens.surface,
      isScrollControlled: true,
      builder: (sheetCtx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.6,
        maxChildSize: 0.9,
        builder: (_, scrollCtrl) => Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 12, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Очередь воспроизведения (${state.queue.length})',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(sheetCtx).pop(),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: ListView.builder(
                controller: scrollCtrl,
                itemCount: state.queue.length,
                itemBuilder: (_, index) {
                  final item = state.queue[index];
                  final active = index == state.currentIndex;
                  return ListTile(
                    leading: Icon(
                      active
                          ? Icons.equalizer_rounded
                          : Icons.music_note_rounded,
                      color: active ? tokens.accent : tokens.textSecondary,
                    ),
                    title: Text(
                      item.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: active ? tokens.accent : tokens.textPrimary,
                        fontWeight: active ? FontWeight.w700 : FontWeight.w400,
                      ),
                    ),
                    subtitle: Text(
                      item.artist,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    onTap: () {
                      Navigator.of(sheetCtx).pop();
                      controller.playAt(index);
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _showSleepTimerSheet(BuildContext context, PlayerUiState state) {
    final controller = ref.read(playerControllerProvider.notifier);
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: context.tokens.surface,
      builder: (sheetCtx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const ListTile(
              leading: Icon(Icons.bedtime_rounded),
              title: Text('Таймер сна'),
              subtitle: Text('Автоматическая пауза воспроизведения'),
            ),
            const Divider(height: 1),
            ListTile(
              title: const Text('Выключить таймер'),
              onTap: () {
                controller.setSleepTimer(null);
                Navigator.of(sheetCtx).pop();
              },
            ),
            for (final mins in const [15, 30, 45, 60])
              ListTile(
                title: Text('Через $mins мин'),
                onTap: () {
                  controller.setSleepTimer(Duration(minutes: mins));
                  Navigator.of(sheetCtx).pop();
                },
              ),
            ListTile(
              title: const Text('После окончания текущего трека'),
              trailing: state.sleepAfterCurrentTrack
                  ? Icon(Icons.check_rounded, color: context.tokens.accent)
                  : null,
              onTap: () {
                controller.setSleepAfterCurrentTrack(true);
                Navigator.of(sheetCtx).pop();
              },
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final appearance = ref.watch(appearanceProvider);
    final state = ref.watch(playerControllerProvider);
    final controller = ref.read(playerControllerProvider.notifier);
    final track = state.currentTrack;

    final maxMs = state.duration.inMilliseconds > 0
        ? state.duration.inMilliseconds.toDouble()
        : 1.0;
    final currentMs = (_draggingSeekMs ?? state.position.inMilliseconds.toDouble())
        .clamp(0.0, maxMs);
    final isOffline =
        track?.localPath != null && File(track!.localPath!).existsSync();

    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.space): () {
          if (state.hasTrack || state.queue.isNotEmpty) {
            controller.togglePlayPause();
          }
        },
        const SingleActivator(LogicalKeyboardKey.arrowLeft): () {
          if (state.hasTrack) {
            controller.seekBy(const Duration(seconds: -5));
          }
        },
        const SingleActivator(LogicalKeyboardKey.arrowRight): () {
          if (state.hasTrack) {
            controller.seekBy(const Duration(seconds: 5));
          }
        },
        const SingleActivator(LogicalKeyboardKey.arrowUp): () {
          controller.setVolume(state.volume + 0.05);
        },
        const SingleActivator(LogicalKeyboardKey.arrowDown): () {
          controller.setVolume(state.volume - 0.05);
        },
        const SingleActivator(LogicalKeyboardKey.keyM): controller.toggleMute,
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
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
          if (track != null)
            IconButton(
              key: const Key('full-player-add-playlist'),
              tooltip: 'Добавить в плейлист',
              onPressed: () => showAddToPlaylistSheet(context, ref, track),
              icon: const Icon(Icons.playlist_add_rounded),
            ),
          if (state.queue.isNotEmpty)
            IconButton(
              key: const Key('full-player-queue-btn'),
              tooltip: 'Очередь (${state.queue.length})',
              onPressed: () => _showQueueSheet(context, state),
              icon: const Icon(Icons.queue_music_rounded),
            ),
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
                tooltip: isOffline
                    ? 'Доступно оффлайн'
                    : 'Скачать оффлайн (кэш + BPM)',
                onPressed: controller.downloadCurrentTrack,
                icon: Icon(
                  isOffline
                      ? Icons.offline_pin_rounded
                      : Icons.download_for_offline_outlined,
                  color: isOffline
                      ? tokens.accentSecondary
                      : tokens.textSecondary,
                ),
              ),
            IconButton(
              key: const Key('full-player-like'),
              tooltip: track.isLiked ? 'Убрать лайк' : 'Нравится',
              onPressed: controller.toggleCurrentLike,
              icon: AnimatedIconPop(
                child: Icon(
                  track.isLiked
                      ? Icons.favorite_rounded
                      : Icons.favorite_border_rounded,
                  key: ValueKey<bool>(track.isLiked),
                  color: track.isLiked ? tokens.accent : tokens.textSecondary,
                ),
              ),
            ),
          ],
        ],
      ),
      body: SafeArea(
        child: Stack(
          children: [
            if (track != null)
              Positioned(
                top: 6,
                right: 16,
                child: Wrap(
                  key: const Key('full-player-top-right-badges'),
                  spacing: 6,
                  runSpacing: 4,
                  alignment: WrapAlignment.end,
                  children: [
                    _HeaderBadge(
                      label: track.source.toUpperCase(),
                      accent: true,
                    ),
                    if (track.bpm != null && track.bpm! > 0)
                      _HeaderBadge(label: '${track.bpm!.round()} BPM'),
                    if (state.queue.length > 1)
                      _HeaderBadge(
                        label: '${state.currentIndex + 1} / ${state.queue.length}',
                      ),
                    if (track.year != null)
                      _HeaderBadge(label: '${track.year}'),
                  ],
                ),
              ),
            Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 34, 20, 12),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 420),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                  Hero(
                    tag: MiniPlayerBar.artworkHeroTag,
                    child: AnimatedScale(
                      scale: state.isPlaying ? 1.0 : 0.94,
                      duration: const Duration(milliseconds: 300),
                      curve: Curves.easeOutCubic,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(
                          maxWidth: 244,
                          maxHeight: 244,
                        ),
                        child: AspectRatio(
                          aspectRatio: 1,
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 320),
                            curve: Curves.easeOutCubic,
                            clipBehavior: Clip.antiAlias,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(22),
                              gradient: LinearGradient(
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                                colors: [
                                  tokens.surfaceElevated,
                                  tokens.surface,
                                ],
                              ),
                              border: Border.all(
                                color: state.isPlaying
                                    ? tokens.accent.withValues(alpha: 0.35)
                                    : tokens.borderSubtle,
                              ),
                              boxShadow: [
                                BoxShadow(
                                  color: (state.isPlaying
                                          ? tokens.accent
                                          : Colors.black)
                                      .withValues(
                                        alpha: state.isPlaying ? 0.16 : 0.25,
                                      ),
                                  blurRadius: state.isPlaying ? 28 : 14,
                                  offset: const Offset(0, 10),
                                ),
                              ],
                            ),
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                AnimatedSwitcher(
                                  duration: const Duration(milliseconds: 280),
                                  child: track?.coverUrl != null &&
                                          track!.coverUrl!.isNotEmpty
                                      ? Image.network(
                                          track.coverUrl!,
                                          key: ValueKey<String>(track.coverUrl!),
                                          fit: BoxFit.cover,
                                          errorBuilder: (_, _, _) => Center(
                                            child: Icon(
                                              state.isPlaying
                                                  ? Icons.music_note_rounded
                                                  : Icons.graphic_eq_rounded,
                                              size: 62,
                                              color: tokens.accent,
                                            ),
                                          ),
                                        )
                                      : Center(
                                          key: ValueKey<String>(
                                            'art-${track?.key ?? 'empty'}',
                                          ),
                                          child: Icon(
                                            state.isPlaying
                                                ? Icons.music_note_rounded
                                                : Icons.graphic_eq_rounded,
                                            size: 62,
                                            color: tokens.accent,
                                          ),
                                        ),
                                ),
                                if (appearance.showFftVisualizer)
                                  Positioned(
                                    left: 0,
                                    right: 0,
                                    bottom: 0,
                                    child: Container(
                                      padding: const EdgeInsets.fromLTRB(
                                        12,
                                        18,
                                        12,
                                        10,
                                      ),
                                      decoration: const BoxDecoration(
                                        gradient: LinearGradient(
                                          begin: Alignment.topCenter,
                                          end: Alignment.bottomCenter,
                                          colors: [
                                            Colors.transparent,
                                            Color(0xCC0E0F12),
                                          ],
                                        ),
                                      ),
                                      child: FftVisualizerWidget(
                                        key: const Key('full-player-fft'),
                                        bands: state.spectrum,
                                        height: 56,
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
                  const SizedBox(height: 16),
                  SmoothEntrance(
                    key: ValueKey<String>(track?.key ?? 'none'),
                    duration: const Duration(milliseconds: 200),
                    slideY: 6.0,
                    child: Column(
                      children: [
                        Text(
                          track?.title ?? 'Трек не выбран',
                          key: const Key('full-player-title'),
                          textAlign: TextAlign.center,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        const SizedBox(height: 3),
                        Text(
                          track != null
                              ? [
                                  track.artist,
                                  if (track.album != null &&
                                      track.album!.isNotEmpty)
                                    track.album!,
                                ].join(' • ')
                              : 'Выберите трек на экране «Моя волна» или в очереди',
                          key: const Key('full-player-artist'),
                          textAlign: TextAlign.center,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                  if (track != null && track.effectiveTags.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 5,
                      runSpacing: 4,
                      alignment: WrapAlignment.center,
                      children: [
                        for (final tag in track.effectiveTags.take(4))
                          Text(
                            '#$tag',
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(
                                  fontSize: 11,
                                  color: tokens.accent.withValues(alpha: 0.85),
                                ),
                          ),
                      ],
                    ),
                  ],
                  SmoothExpand(
                    visible: state.errorMessage != null,
                    child: state.errorMessage != null
                        ? Padding(
                            padding: const EdgeInsets.only(top: 10),
                            child: Container(
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(
                                color: Theme.of(
                                  context,
                                ).colorScheme.error.withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                  color: Theme.of(
                                    context,
                                  ).colorScheme.error.withValues(alpha: 0.4),
                                ),
                              ),
                              child: Column(
                                children: [
                                  Text(
                                    state.errorMessage!,
                                    textAlign: TextAlign.center,
                                    style: Theme.of(context).textTheme.bodySmall
                                        ?.copyWith(
                                          color: Theme.of(
                                            context,
                                          ).colorScheme.error,
                                        ),
                                  ),
                                  if (state.hasTrack) ...[
                                    const SizedBox(height: 6),
                                    OutlinedButton.icon(
                                      onPressed: () =>
                                          controller.playAt(state.currentIndex),
                                      icon: const Icon(
                                        Icons.refresh_rounded,
                                        size: 15,
                                      ),
                                      label: const Text('Повторить'),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          )
                        : const SizedBox.shrink(),
                  ),
                  const SizedBox(height: 10),
                  Slider(
                    key: const Key('full-player-slider'),
                    value: currentMs,
                    max: maxMs,
                    onChanged: state.hasTrack
                        ? (val) {
                            setState(() => _draggingSeekMs = val);
                            controller.seek(Duration(milliseconds: val.round()));
                          }
                        : null,
                    onChangeEnd: state.hasTrack
                        ? (val) {
                            setState(() => _draggingSeekMs = null);
                            controller.seek(Duration(milliseconds: val.round()));
                          }
                        : null,
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          _formatDuration(
                            Duration(milliseconds: currentMs.round()),
                          ),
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
                  // Transport controls: Shuffle | Prev | Play/Pause | Next | Repeat
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      IconButton(
                        key: const Key('full-player-shuffle'),
                        tooltip: 'Перемешать',
                        onPressed: controller.toggleShuffle,
                        icon: Icon(
                          Icons.shuffle_rounded,
                          color: state.isShuffleEnabled
                              ? tokens.accent
                              : tokens.textSecondary,
                        ),
                      ),
                      const SizedBox(width: 6),
                      IconButton(
                        key: const Key('full-player-prev'),
                        tooltip: 'Предыдущий трек',
                        onPressed: state.hasTrack
                            ? controller.skipPrevious
                            : null,
                        iconSize: 32,
                        icon: const Icon(Icons.skip_previous_rounded),
                      ),
                      const SizedBox(width: 12),
                      FilledButton(
                        key: const Key('full-player-play-pause'),
                        onPressed: state.hasTrack || state.queue.isNotEmpty
                            ? controller.togglePlayPause
                            : null,
                        style: FilledButton.styleFrom(
                          shape: const CircleBorder(),
                          padding: const EdgeInsets.all(14),
                        ),
                        child: state.isBuffering
                            ? const SizedBox(
                                width: 26,
                                height: 26,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2.5,
                                  color: Color(0xFF0E0F12),
                                ),
                              )
                            : AnimatedIconPop(
                                child: Icon(
                                  state.isPlaying
                                      ? Icons.pause_rounded
                                      : Icons.play_arrow_rounded,
                                  key: ValueKey<bool>(state.isPlaying),
                                  size: 28,
                                ),
                              ),
                      ),
                      const SizedBox(width: 12),
                      IconButton(
                        key: const Key('full-player-next'),
                        tooltip: 'Следующий трек',
                        onPressed: state.canSkipNext
                            ? controller.skipNext
                            : null,
                        iconSize: 32,
                        icon: const Icon(Icons.skip_next_rounded),
                      ),
                      const SizedBox(width: 6),
                      IconButton(
                        key: const Key('full-player-repeat'),
                        tooltip: switch (state.repeatMode) {
                          PlaybackRepeatMode.off => 'Повтор выключен',
                          PlaybackRepeatMode.all => 'Повторять очередь',
                          PlaybackRepeatMode.one => 'Повторять трек',
                        },
                        onPressed: controller.cycleRepeatMode,
                        icon: Icon(
                          state.repeatMode == PlaybackRepeatMode.one
                              ? Icons.repeat_one_rounded
                              : Icons.repeat_rounded,
                          color: state.repeatMode != PlaybackRepeatMode.off
                              ? tokens.accent
                              : tokens.textSecondary,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  // Pro controls strip: -10s | Speed | Sleep Timer | +10s
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    alignment: WrapAlignment.center,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      IconButton(
                        key: const Key('full-player-back-10'),
                        tooltip: 'Назад на 10 сек',
                        onPressed: state.hasTrack
                            ? () => controller.seekBy(
                                  const Duration(seconds: -10),
                                )
                            : null,
                        icon: const Icon(Icons.replay_10_rounded, size: 22),
                      ),
                      PopupMenuButton<double>(
                        key: const Key('full-player-speed'),
                        tooltip: 'Скорость воспроизведения',
                        onSelected: controller.setSpeed,
                        itemBuilder: (_) => [
                          for (final s in const [0.5, 0.75, 1.0, 1.25, 1.5, 2.0])
                            PopupMenuItem<double>(
                              value: s,
                              child: Text('${s}x'),
                            ),
                        ],
                        child: Chip(
                          visualDensity: VisualDensity.compact,
                          avatar: const Icon(Icons.speed_rounded, size: 15),
                          label: Text('${state.speed}x'),
                        ),
                      ),
                      ActionChip(
                        key: const Key('full-player-sleep-timer'),
                        visualDensity: VisualDensity.compact,
                        avatar: Icon(
                          Icons.bedtime_outlined,
                          size: 15,
                          color: (state.sleepTimerRemaining != null ||
                                  state.sleepAfterCurrentTrack)
                              ? tokens.accent
                              : null,
                        ),
                        label: Text(
                          state.sleepTimerRemaining != null
                              ? _formatDuration(state.sleepTimerRemaining!)
                              : state.sleepAfterCurrentTrack
                              ? 'До конца'
                              : 'Сон',
                        ),
                        onPressed: () => _showSleepTimerSheet(context, state),
                      ),
                      IconButton(
                        key: const Key('full-player-fwd-10'),
                        tooltip: 'Вперёд на 10 сек',
                        onPressed: state.hasTrack
                            ? () => controller.seekBy(
                                  const Duration(seconds: 10),
                                )
                            : null,
                        icon: const Icon(Icons.forward_10_rounded, size: 22),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  // Volume bar
                  Row(
                    children: [
                      IconButton(
                        key: const Key('full-player-mute'),
                        tooltip: state.isMuted ? 'Включить звук' : 'Без звука',
                        onPressed: controller.toggleMute,
                        icon: Icon(
                          state.isMuted || state.volume == 0
                              ? Icons.volume_off_rounded
                              : state.volume < 0.5
                              ? Icons.volume_down_rounded
                              : Icons.volume_up_rounded,
                          size: 20,
                          color: tokens.textSecondary,
                        ),
                      ),
                      Expanded(
                        child: Slider(
                          key: const Key('full-player-volume'),
                          value: state.isMuted ? 0.0 : state.volume,
                          min: 0.0,
                          max: 1.0,
                          onChanged: controller.setVolume,
                        ),
                      ),
                      SizedBox(
                        width: 36,
                        child: Text(
                          '${((state.isMuted ? 0.0 : state.volume) * 100).round()}%',
                          textAlign: TextAlign.end,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
          ],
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

class _HeaderBadge extends StatelessWidget {
  const _HeaderBadge({required this.label, this.accent = false});

  final String label;
  final bool accent;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: accent
            ? tokens.accent.withValues(alpha: 0.14)
            : tokens.surfaceElevated,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: accent
              ? tokens.accent.withValues(alpha: 0.45)
              : tokens.borderSubtle,
        ),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w600,
          color: accent ? tokens.accent : tokens.textSecondary,
        ),
      ),
    );
  }
}
