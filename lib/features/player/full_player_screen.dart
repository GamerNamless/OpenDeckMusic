import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:opendeck_music_source_api/music_source_api.dart';

import '../../core/router/app_router.dart';
import '../../core/system/network_proxy_plugin.dart';
import '../../core/theme/app_theme.dart';
import '../../domain/audio/offline_cache_policy.dart';
import '../../shared/widgets/app_backdrop.dart';
import '../../shared/widgets/artwork_cache.dart';
import '../../shared/widgets/mini_player_bar.dart';
import '../../shared/widgets/smooth_animations.dart';
import '../wave/playlist_dialogs.dart';
import 'player_controller.dart';
import 'widgets/equalizer_sheet.dart';
import 'widgets/lyrics_panel.dart';

/// Full-screen player bound live to [playerControllerProvider] with real album
/// cover art, glass transport deck, queue sheet and desktop/phone layouts.
class FullPlayerScreen extends ConsumerStatefulWidget {
  const FullPlayerScreen({super.key});

  @override
  ConsumerState<FullPlayerScreen> createState() => _FullPlayerScreenState();
}

class _FullPlayerScreenState extends ConsumerState<FullPlayerScreen> {
  bool _showLyrics = false;

  void _showQueueSheet(BuildContext context, PlayerUiState _) {
    final tokens = context.tokens;

    showModalBottomSheet<void>(
      context: context,
      backgroundColor: tokens.surfaceElevated,
      isScrollControlled: true,
      builder: (sheetCtx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.65,
        maxChildSize: 0.92,
        builder: (_, scrollCtrl) => Consumer(
          builder: (context, ref, _) {
            final queuePair = ref.watch(
              playerControllerProvider.select(
                (s) => (queue: s.queue, currentIndex: s.currentIndex),
              ),
            );
            final controller = ref.read(playerControllerProvider.notifier);
            return Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 4, 12, 10),
                  child: Row(
                    children: [
                      Container(
                        width: 36,
                        height: 36,
                        decoration: BoxDecoration(
                          color: tokens.accent.withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(11),
                        ),
                        child: Icon(
                          Icons.queue_music_rounded,
                          color: tokens.accent,
                          size: 19,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Очередь воспроизведения (${queuePair.queue.length})',
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                            Text(
                              'Перетаскивайте ☰, чтобы менять порядок треков',
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ],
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
                  child: ReorderableListView.builder(
                    scrollController: scrollCtrl,
                    buildDefaultDragHandles: false,
                    padding: const EdgeInsets.fromLTRB(8, 8, 8, 16),
                    itemCount: queuePair.queue.length,
                    onReorderItem: (oldIndex, newIndex) =>
                        controller.reorderQueue(
                          oldIndex,
                          newIndex,
                          adjustForRemoval: false,
                        ),
                    itemBuilder: (_, index) {
                      final item = queuePair.queue[index];
                      final active = index == queuePair.currentIndex;
                      return Material(
                        key: ValueKey<String>('sheet-queue-${item.key}-$index'),
                        color: active
                            ? tokens.accent.withValues(alpha: 0.10)
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(12),
                        child: ListTile(
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                            side: BorderSide(
                              color: active
                                  ? tokens.accent.withValues(alpha: 0.28)
                                  : Colors.transparent,
                            ),
                          ),
                          leading: Icon(
                            active
                                ? Icons.equalizer_rounded
                                : Icons.music_note_rounded,
                            color: active
                                ? tokens.accent
                                : tokens.textSecondary,
                          ),
                          title: Text(
                            item.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: active
                                  ? tokens.accent
                                  : tokens.textPrimary,
                              fontWeight: active
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                            ),
                          ),
                          subtitle: Text(
                            item.artist,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          trailing: ReorderableDragStartListener(
                            index: index,
                            child: Padding(
                              padding: const EdgeInsets.all(6),
                              child: Icon(
                                Icons.drag_handle_rounded,
                                color: tokens.textSecondary,
                              ),
                            ),
                          ),
                          onTap: () {
                            Navigator.of(sheetCtx).pop();
                            controller.playAt(index);
                          },
                        ),
                      );
                    },
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  void _showSleepTimerSheet(BuildContext context, PlayerUiState state) {
    final controller = ref.read(playerControllerProvider.notifier);
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: context.tokens.surfaceElevated,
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
    // Value-equal record prevents rebuilding FullPlayerScreen on every position tick!
    final sel = ref.watch(
      playerControllerProvider.select(
        (s) => (
          queue: s.queue,
          currentIndex: s.currentIndex,
          status: s.status,
          duration: s.duration,
          volume: s.volume,
          isMuted: s.isMuted,
          speed: s.speed,
          isShuffleEnabled: s.isShuffleEnabled,
          repeatMode: s.repeatMode,
          sleepTimerRemaining: s.sleepTimerRemaining,
          sleepAfterCurrentTrack: s.sleepAfterCurrentTrack,
          isLoadingQueue: s.isLoadingQueue,
          isDownloadingCurrent: s.isDownloadingCurrent,
          errorMessage: s.errorMessage,
        ),
      ),
    );
    final state = PlayerUiState(
      queue: sel.queue,
      currentIndex: sel.currentIndex,
      status: sel.status,
      duration: sel.duration,
      volume: sel.volume,
      isMuted: sel.isMuted,
      speed: sel.speed,
      isShuffleEnabled: sel.isShuffleEnabled,
      repeatMode: sel.repeatMode,
      sleepTimerRemaining: sel.sleepTimerRemaining,
      sleepAfterCurrentTrack: sel.sleepAfterCurrentTrack,
      isLoadingQueue: sel.isLoadingQueue,
      isDownloadingCurrent: sel.isDownloadingCurrent,
      errorMessage: sel.errorMessage,
    );
    final netPolicy = ref.watch(
      networkPolicyControllerProvider.select(
        (p) => (proxyUrl: p.proxyUrl, dataSaver: p.dataSaver),
      ),
    );
    final controller = ref.read(playerControllerProvider.notifier);
    final track = state.currentTrack;
    final width = MediaQuery.sizeOf(context).width;
    final narrowPhone = width < 440;
    final wide = switch (tokens.playerLayoutStyle) {
      PlayerLayoutStyle.split => width >= 820,
      PlayerLayoutStyle.compact => false,
      PlayerLayoutStyle.auto => width >= 1040,
    };

    final isOffline = OfflineCachePolicy.isValidAudioFile(track?.localPath);

    final artwork = (_showLyrics && track != null)
        ? SizedBox(
            width: wide
                ? (tokens.coverSize + 92).clamp(260.0, 380.0)
                : double.infinity,
            child: _SyncedLyricsBridge(
              track: track,
              onSeek: controller.seek,
            ),
          )
        : _buildArtwork(
            context,
            tokens,
            state,
            track,
            wide
                ? (tokens.coverSize + 92).clamp(240.0, 352.0)
                : tokens.coverSize.clamp(170.0, 248.0),
            proxyUrl: netPolicy.proxyUrl,
            dataSaver: netPolicy.dataSaver,
          );
    final info = _buildInfo(context, tokens, state, track, wide: wide);
    final topSection = wide
        ? Row(
            key: const Key('full-player-wide-layout'),
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              artwork,
              const SizedBox(width: 42),
              Expanded(child: info),
            ],
          )
        : Column(
            key: const Key('full-player-compact-layout'),
            mainAxisSize: MainAxisSize.min,
            children: [artwork, const SizedBox(height: 16), info],
          );
    final deck = _buildControlsDeck(
      context,
      tokens,
      state,
      controller,
    );

    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.space): () {
          if (state.hasTrack || state.queue.isNotEmpty) {
            controller.togglePlayPause();
          }
        },
        const SingleActivator(LogicalKeyboardKey.arrowLeft): () {
          if (state.hasTrack) controller.seekBy(const Duration(seconds: -5));
        },
        const SingleActivator(LogicalKeyboardKey.arrowRight): () {
          if (state.hasTrack) controller.seekBy(const Duration(seconds: 5));
        },
        const SingleActivator(LogicalKeyboardKey.arrowUp): () {
          controller.setVolume(state.volume + 0.05);
        },
        const SingleActivator(LogicalKeyboardKey.arrowDown): () {
          controller.setVolume(state.volume - 0.05);
        },
        const SingleActivator(LogicalKeyboardKey.keyM): controller.toggleMute,
        const SingleActivator(LogicalKeyboardKey.keyL): () {
          if (track != null) setState(() => _showLyrics = !_showLyrics);
        },
        const SingleActivator(LogicalKeyboardKey.keyE): () {
          showEqualizerSheet(context);
        },
      },
      child: Focus(
        autofocus: true,
        child: AppBackdrop(
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (tokens.ambientGradient &&
                  track?.coverUrl != null &&
                  track!.coverUrl!.isNotEmpty)
                Positioned.fill(
                  child: RepaintBoundary(
                    child: IgnorePointer(
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          Image.network(
                            track.coverUrl!,
                            cacheWidth: 64,
                            filterQuality: FilterQuality.low,
                            fit: BoxFit.cover,
                            color: Colors.black.withValues(alpha: 0.84),
                            colorBlendMode: BlendMode.darken,
                            errorBuilder: (_, _, _) => const SizedBox.shrink(),
                          ),
                          DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: RadialGradient(
                                center: const Alignment(0, -0.3),
                                radius: 1.15,
                                colors: [
                                  tokens.accent.withValues(alpha: 0.14),
                                  tokens.canvas.withValues(alpha: 0.65),
                                  tokens.canvas.withValues(alpha: 0.90),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              Scaffold(
                backgroundColor: Colors.transparent,
                appBar: AppBar(
                  backgroundColor: Colors.transparent,
                  surfaceTintColor: Colors.transparent,
                  leading: IconButton(
                    key: const Key('full-player-close'),
                    tooltip: 'Назад / Свернуть плеер',
                    onPressed: () {
                      if (context.canPop()) {
                        context.pop();
                      } else {
                        context.go(AppRoutes.wave);
                      }
                    },
                    icon: const Icon(
                      Icons.keyboard_arrow_down_rounded,
                      size: 30,
                    ),
                  ),
                  title: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (!wide)
                        Container(
                          width: 36,
                          height: 4,
                          margin: const EdgeInsets.only(bottom: 5),
                          decoration: BoxDecoration(
                            color: tokens.textSecondary.withValues(alpha: 0.38),
                            borderRadius: BorderRadius.circular(999),
                          ),
                        ),
                      Text(
                        narrowPhone ? 'Плеер' : 'Сейчас играет',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                  centerTitle: !narrowPhone,
                  actions: [
                IconButton(
                  key: const Key('full-player-eq-btn'),
                  tooltip: 'Эквалайзер и звук',
                  visualDensity: narrowPhone ? VisualDensity.compact : null,
                  padding: narrowPhone ? const EdgeInsets.all(4) : null,
                  constraints: narrowPhone
                      ? const BoxConstraints(minWidth: 34, minHeight: 34)
                      : null,
                  onPressed: () => showEqualizerSheet(context),
                  icon: Icon(
                    Icons.graphic_eq_rounded,
                    size: narrowPhone ? 20 : 24,
                  ),
                ),
                if (track != null)
                  IconButton(
                    key: const Key('full-player-lyrics-btn'),
                    tooltip: _showLyrics ? 'Показать обложку' : 'Текст песни (.lrc)',
                    visualDensity: narrowPhone ? VisualDensity.compact : null,
                    padding: narrowPhone ? const EdgeInsets.all(4) : null,
                    constraints: narrowPhone
                        ? const BoxConstraints(minWidth: 34, minHeight: 34)
                        : null,
                    onPressed: () => setState(() => _showLyrics = !_showLyrics),
                    icon: Icon(
                      _showLyrics ? Icons.album_outlined : Icons.lyrics_outlined,
                      size: narrowPhone ? 20 : 24,
                      color: _showLyrics ? tokens.accent : null,
                    ),
                  ),
                if (track != null)
                  IconButton(
                    key: const Key('full-player-add-playlist'),
                    tooltip: 'Добавить в плейлист',
                    visualDensity: narrowPhone ? VisualDensity.compact : null,
                    padding: narrowPhone ? const EdgeInsets.all(4) : null,
                    constraints: narrowPhone
                        ? const BoxConstraints(minWidth: 34, minHeight: 34)
                        : null,
                    onPressed: () =>
                        showAddToPlaylistSheet(context, ref, track),
                    icon: Icon(
                      Icons.playlist_add_rounded,
                      size: narrowPhone ? 20 : 24,
                    ),
                  ),
                if (state.queue.isNotEmpty)
                  IconButton(
                    key: const Key('full-player-queue-btn'),
                    tooltip: 'Очередь (${state.queue.length})',
                    visualDensity: narrowPhone ? VisualDensity.compact : null,
                    padding: narrowPhone ? const EdgeInsets.all(4) : null,
                    constraints: narrowPhone
                        ? const BoxConstraints(minWidth: 34, minHeight: 34)
                        : null,
                    onPressed: () => _showQueueSheet(context, state),
                    icon: Icon(
                      Icons.queue_music_rounded,
                      size: narrowPhone ? 20 : 24,
                    ),
                  ),
                if (track != null) ...[
                  if (state.isDownloadingCurrent)
                    const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 10),
                      child: SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    )
                  else
                    IconButton(
                      key: const Key('full-player-download'),
                      tooltip: isOffline
                          ? 'Уже сохранено оффлайн'
                          : 'Скачать оффлайн (кэш + BPM)',
                      visualDensity: narrowPhone ? VisualDensity.compact : null,
                      padding: narrowPhone ? const EdgeInsets.all(4) : null,
                      constraints: narrowPhone
                          ? const BoxConstraints(minWidth: 34, minHeight: 34)
                          : null,
                      onPressed: isOffline
                          ? null
                          : controller.downloadCurrentTrack,
                      icon: Icon(
                        isOffline
                            ? Icons.offline_pin_rounded
                            : Icons.download_for_offline_outlined,
                        size: narrowPhone ? 20 : 24,
                        color: isOffline
                            ? tokens.accentSecondary
                            : tokens.textSecondary,
                      ),
                    ),
                  IconButton(
                    key: const Key('full-player-like'),
                    tooltip: track.isLiked ? 'Убрать лайк' : 'Нравится',
                    visualDensity: narrowPhone ? VisualDensity.compact : null,
                    padding: narrowPhone ? const EdgeInsets.all(4) : null,
                    constraints: narrowPhone
                        ? const BoxConstraints(minWidth: 34, minHeight: 34)
                        : null,
                    onPressed: controller.toggleCurrentLike,
                    icon: AnimatedIconPop(
                      child: Icon(
                        track.isLiked
                            ? Icons.favorite_rounded
                            : Icons.favorite_border_rounded,
                        key: ValueKey<bool>(track.isLiked),
                        size: narrowPhone ? 20 : 24,
                        color: track.isLiked
                            ? tokens.accent
                            : tokens.textSecondary,
                      ),
                    ),
                  ),
                ],
              ],
            ),
            body: SafeArea(
              child: SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(
                  wide ? 32 : 20,
                  wide ? 26 : 12,
                  wide ? 32 : 20,
                  24,
                ),
                child: Center(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: wide ? 980 : 460),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        topSection,
                        SizedBox(height: wide ? 24 : 10),
                        deck,
                        if (wide) ...[
                          const SizedBox(height: 14),
                          Text(
                            'ПРОБЕЛ — пауза  •  ← / → — ±5 сек  •  M — звук  •  L — текст  •  E — EQ',
                            style: Theme.of(context).textTheme.labelMedium
                                ?.copyWith(fontSize: 10, letterSpacing: 0.4),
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
        ),
      ),
    );
  }

  Widget _buildArtwork(
    BuildContext context,
    DesignTokens tokens,
    PlayerUiState state,
    Track? track,
    double size, {
    String? proxyUrl,
    bool dataSaver = false,
  }) {
    final radius = switch (tokens.coverShape) {
      CoverArtShape.circle => size / 2,
      CoverArtShape.square => 10.0,
      CoverArtShape.rounded => 28.0,
    };
    final glow = tokens.glowIntensity.clamp(0.0, 1.8);
    final animMs = (200 * tokens.animationScale).round().clamp(0, 360);
    return Hero(
      tag: MiniPlayerBar.artworkHeroTag,
      child: RepaintBoundary(
        child: AnimatedScale(
          scale: state.isPlaying ? 1.0 : 0.95,
          duration: Duration(milliseconds: animMs),
          curve: Curves.easeOutCubic,
        child: SizedBox(
          width: size,
          height: size,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 260),
            curve: Curves.easeOutCubic,
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(radius),
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  tokens.surfaceElevated,
                  Color.lerp(tokens.surface, tokens.accent, 0.065)!,
                  tokens.surface,
                ],
              ),
              border: Border.all(
                color: state.isPlaying
                    ? tokens.accent.withValues(alpha: 0.62)
                    : Colors.white.withValues(alpha: 0.10),
                width: 1.4,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(
                    alpha: state.isPlaying ? 0.58 : 0.38,
                  ),
                  blurRadius: state.isPlaying ? 44 : 26,
                  offset: Offset(0, state.isPlaying ? 20 : 12),
                ),
                if (state.isPlaying && glow > 0)
                  BoxShadow(
                    color: tokens.accent.withValues(
                      alpha: (0.20 * glow).clamp(0.0, 0.34),
                    ),
                    blurRadius: 62,
                    spreadRadius: 4,
                  ),
              ],
            ),
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 280),
              child: track?.coverUrl != null && track!.coverUrl!.isNotEmpty
                  ? CachedArtworkImage(
                      key: ValueKey<String>(track.coverUrl!),
                      url: track.coverUrl!,
                      logicalSize: size,
                      fit: BoxFit.cover,
                      width: size,
                      height: size,
                      proxyUrl: proxyUrl,
                      dataSaver: dataSaver,
                      errorBuilder: (_, _, _) =>
                          _artworkFallback(tokens, state, size),
                    )
                  : _artworkFallback(
                      tokens,
                      state,
                      size,
                      key: ValueKey<String>('art-${track?.key ?? 'empty'}'),
                    ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _artworkFallback(
    DesignTokens tokens,
    PlayerUiState state,
    double size, {
    Key? key,
  }) {
    return Center(
      key: key,
      child: Container(
        width: size * 0.38,
        height: size * 0.38,
        decoration: BoxDecoration(
          color: tokens.accent.withValues(alpha: 0.10),
          shape: BoxShape.circle,
          border: Border.all(color: tokens.accent.withValues(alpha: 0.20)),
        ),
        child: Icon(
          state.isPlaying ? Icons.graphic_eq_rounded : Icons.music_note_rounded,
          size: size * 0.19,
          color: tokens.accent,
        ),
      ),
    );
  }

  Widget _buildInfo(
    BuildContext context,
    DesignTokens tokens,
    PlayerUiState state,
    Track? track, {
    required bool wide,
  }) {
    final align = wide ? CrossAxisAlignment.start : CrossAxisAlignment.center;
    final textAlign = wide ? TextAlign.left : TextAlign.center;
    final tags = track?.effectiveTags ?? const <String>[];
    return SmoothEntrance(
      key: ValueKey<String>(track?.key ?? 'none'),
      duration: const Duration(milliseconds: 220),
      slideY: 6.0,
      child: Column(
        crossAxisAlignment: align,
        children: [
          if (track != null && tokens.showPlayerBadges) ...[
            Wrap(
              key: const Key('full-player-top-right-badges'),
              spacing: 6,
              runSpacing: 4,
              alignment: wide ? WrapAlignment.start : WrapAlignment.center,
              children: [
                _HeaderBadge(label: track.source.toUpperCase(), accent: true),
                if (track.bpm != null && track.bpm! > 0)
                  _HeaderBadge(label: '${track.bpm!.round()} BPM'),
                if (state.queue.length > 1)
                  _HeaderBadge(
                    label: '${state.currentIndex + 1} / ${state.queue.length}',
                  ),
                if (track.year != null) _HeaderBadge(label: '${track.year}'),
              ],
            ),
            const SizedBox(height: 12),
          ],
          Text(
            track?.title ?? 'Трек не выбран',
            key: const Key('full-player-title'),
            textAlign: textAlign,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.titleLarge?.copyWith(
              fontSize: wide ? 31 : 20,
              fontWeight: FontWeight.w800,
              letterSpacing: wide ? -0.9 : -0.4,
              height: 1.12,
            ),
          ),
          const SizedBox(height: 5),
          Text(
            track != null
                ? [
                    track.artist,
                    if (track.album != null && track.album!.isNotEmpty)
                      track.album!,
                  ].join(' • ')
                : 'Выберите трек на экране «Моя волна» или в очереди',
            key: const Key('full-player-artist'),
            textAlign: textAlign,
            maxLines: wide ? 2 : 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              fontSize: wide ? 14 : 12,
              color: tokens.textSecondary,
              height: 1.35,
            ),
          ),
          if (track != null && tokens.showTrackTags && tags.isNotEmpty) ...[
            const SizedBox(height: 9),
            Wrap(
              spacing: 6,
              runSpacing: 5,
              alignment: wide ? WrapAlignment.start : WrapAlignment.center,
              children: [
                for (final tag in tags.take(5))
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: tokens.accent.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(
                        color: tokens.accent.withValues(alpha: 0.2),
                      ),
                    ),
                    child: Text(
                      '#$tag',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        fontSize: 10.5,
                        color: tokens.accent.withValues(alpha: 0.9),
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
              ],
            ),
          ],
          SmoothExpand(
            visible: state.errorMessage != null,
            child: state.errorMessage != null
                ? Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: Theme.of(context).colorScheme.error
                            .withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: Theme.of(context).colorScheme.error
                              .withValues(alpha: 0.4),
                        ),
                      ),
                      child: Column(
                        children: [
                          Text(
                            state.errorMessage!,
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(
                                  color: Theme.of(context).colorScheme.error,
                                ),
                          ),
                          if (state.hasTrack) ...[
                            const SizedBox(height: 6),
                            OutlinedButton.icon(
                              onPressed: () => ref
                                  .read(playerControllerProvider.notifier)
                                  .playAt(state.currentIndex),
                              icon: const Icon(Icons.refresh_rounded, size: 15),
                              label: const Text('Повторить'),
                            ),
                          ],
                        ],
                      ),
                    ),
                  )
                : const SizedBox.shrink(),
          ),
        ],
      ),
    );
  }

  Widget _buildControlsDeck(
    BuildContext context,
    DesignTokens tokens,
    PlayerUiState state,
    PlayerController controller,
  ) {
    final shuffleActive = state.isShuffleEnabled;
    final repeatActive = state.repeatMode != PlaybackRepeatMode.off;
    return FrostedGlassBox(
      borderRadius: tokens.cardRadius + 10,
      padding: const EdgeInsets.fromLTRB(18, 10, 18, 14),
      shadows: [
        BoxShadow(
          color: Colors.black.withValues(alpha: 0.32),
          blurRadius: 32,
          offset: const Offset(0, 16),
        ),
      ],
      child: Column(
        children: [
          _FullPlayerSeekSection(
            hasTrack: state.hasTrack,
            onSeek: controller.seek,
          ),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              _ToggleControlButton(
                key: const Key('full-player-shuffle'),
                tooltip: shuffleActive ? 'Перемешивание: вкл' : 'Перемешать',
                active: shuffleActive,
                icon: Icons.shuffle_rounded,
                onPressed: controller.toggleShuffle,
              ),
              const SizedBox(width: 6),
              IconButton(
                key: const Key('full-player-prev'),
                tooltip: 'Предыдущий трек',
                onPressed: state.hasTrack ? controller.skipPrevious : null,
                iconSize: 36,
                icon: const Icon(Icons.skip_previous_rounded),
              ),
              const SizedBox(width: 12),
              FilledButton(
                key: const Key('full-player-play-pause'),
                onPressed: state.hasTrack || state.queue.isNotEmpty
                    ? controller.togglePlayPause
                    : null,
                style: FilledButton.styleFrom(
                  backgroundColor: tokens.accent,
                  foregroundColor: const Color(0xFF101114),
                  shape: const CircleBorder(),
                  padding: const EdgeInsets.all(18),
                  elevation: 4,
                  shadowColor: tokens.accent.withValues(alpha: 0.48),
                ),
                child: state.isBuffering
                    ? const SizedBox(
                        width: 28,
                        height: 28,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.5,
                          color: Color(0xFF101114),
                        ),
                      )
                    : AnimatedIconPop(
                        child: Icon(
                          state.isPlaying
                              ? Icons.pause_rounded
                              : Icons.play_arrow_rounded,
                          key: ValueKey<bool>(state.isPlaying),
                          size: 32,
                        ),
                      ),
              ),
              const SizedBox(width: 12),
              IconButton(
                key: const Key('full-player-next'),
                tooltip: 'Следующий трек',
                onPressed: state.canSkipNext ? controller.skipNext : null,
                iconSize: 36,
                icon: const Icon(Icons.skip_next_rounded),
              ),
              const SizedBox(width: 6),
              _ToggleControlButton(
                key: const Key('full-player-repeat'),
                tooltip: switch (state.repeatMode) {
                  PlaybackRepeatMode.off => 'Повтор выключен',
                  PlaybackRepeatMode.all => 'Повторять очередь',
                  PlaybackRepeatMode.one => 'Повторять трек',
                },
                active: repeatActive,
                icon: state.repeatMode == PlaybackRepeatMode.one
                    ? Icons.repeat_one_rounded
                    : Icons.repeat_rounded,
                onPressed: controller.cycleRepeatMode,
              ),
            ],
          ),
          const SizedBox(height: 8),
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
                    ? () => controller.seekBy(const Duration(seconds: -10))
                    : null,
                icon: const Icon(Icons.replay_10_rounded, size: 22),
              ),
              PopupMenuButton<double>(
                key: const Key('full-player-speed'),
                tooltip: 'Скорость воспроизведения',
                onSelected: controller.setSpeed,
                itemBuilder: (_) => [
                  for (final s in const [0.5, 0.75, 1.0, 1.25, 1.5, 2.0])
                    PopupMenuItem<double>(value: s, child: Text('${s}x')),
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
                  color:
                      (state.sleepTimerRemaining != null ||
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
                    ? () => controller.seekBy(const Duration(seconds: 10))
                    : null,
                icon: const Icon(Icons.forward_10_rounded, size: 22),
              ),
            ],
          ),
          Divider(
            height: 22,
            color: tokens.borderSubtle.withValues(alpha: 0.65),
          ),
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
                width: 38,
                child: Text(
                  '${((state.isMuted ? 0.0 : state.volume) * 100).round()}%',
                  textAlign: TextAlign.end,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ],
          ),
        ],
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

class _FullPlayerSeekSection extends ConsumerStatefulWidget {
  const _FullPlayerSeekSection({
    required this.hasTrack,
    required this.onSeek,
  });

  final bool hasTrack;
  final ValueChanged<Duration> onSeek;

  @override
  ConsumerState<_FullPlayerSeekSection> createState() =>
      _FullPlayerSeekSectionState();
}

class _FullPlayerSeekSectionState extends ConsumerState<_FullPlayerSeekSection> {
  double? _draggingSeekMs;

  @override
  Widget build(BuildContext context) {
    final timing = ref.watch(
      playerControllerProvider.select((s) => (s.position, s.duration)),
    );
    final maxMs = timing.$2.inMilliseconds > 0
        ? timing.$2.inMilliseconds.toDouble()
        : 1.0;
    final currentMs = (_draggingSeekMs ?? timing.$1.inMilliseconds.toDouble())
        .clamp(0.0, maxMs);

    return RepaintBoundary(
      child: Column(
        children: [
          SliderTheme(
            data: Theme.of(context).sliderTheme.copyWith(
              trackHeight: _draggingSeekMs != null ? 7.0 : 4.5,
              thumbShape: RoundSliderThumbShape(
                enabledThumbRadius: _draggingSeekMs != null ? 9.0 : 7.0,
              ),
            ),
            child: Slider(
              key: const Key('full-player-slider'),
              value: currentMs,
              max: maxMs,
              onChanged: widget.hasTrack
                  ? (val) {
                      setState(() => _draggingSeekMs = val);
                      widget.onSeek(Duration(milliseconds: val.round()));
                    }
                  : null,
              onChangeEnd: widget.hasTrack
                  ? (val) {
                      setState(() => _draggingSeekMs = null);
                      widget.onSeek(Duration(milliseconds: val.round()));
                    }
                  : null,
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  _FullPlayerScreenState._formatDuration(
                    Duration(milliseconds: currentMs.round()),
                  ),
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                Text(
                  _FullPlayerScreenState._formatDuration(timing.$2),
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SyncedLyricsBridge extends ConsumerWidget {
  const _SyncedLyricsBridge({
    required this.track,
    required this.onSeek,
  });

  final Track track;
  final ValueChanged<Duration> onSeek;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final position = ref.watch(
      playerControllerProvider.select((s) => s.position),
    );
    return LyricsPanel(track: track, position: position, onSeek: onSeek);
  }
}

class _ToggleControlButton extends StatelessWidget {
  const _ToggleControlButton({
    super.key,
    required this.tooltip,
    required this.active,
    required this.icon,
    required this.onPressed,
  });

  final String tooltip;
  final bool active;
  final IconData icon;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onPressed,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: active
                  ? tokens.accent.withValues(alpha: 0.18)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: active
                    ? tokens.accent.withValues(alpha: 0.45)
                    : Colors.transparent,
              ),
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  icon,
                  size: 21,
                  color: active ? tokens.accent : tokens.textSecondary,
                ),
                if (active) ...[
                  const SizedBox(height: 2),
                  Container(
                    width: 4,
                    height: 4,
                    decoration: BoxDecoration(
                      color: tokens.accent,
                      shape: BoxShape.circle,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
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
            : tokens.surfaceElevated.withValues(alpha: 0.78),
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
