import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:opendeck_music_source_api/music_source_api.dart';

import '../../core/router/app_router.dart';
import '../../core/theme/app_theme.dart';
import '../../shared/widgets/smooth_animations.dart';
import '../player/player_controller.dart';
import 'playlist_dialogs.dart';
import 'wave_controller.dart';

class WaveScreen extends ConsumerStatefulWidget {
  const WaveScreen({super.key});

  @override
  ConsumerState<WaveScreen> createState() => _WaveScreenState();
}

class _WaveScreenState extends ConsumerState<WaveScreen> {
  final TextEditingController _searchController = TextEditingController();
  final ScrollController _scrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_handleScroll);
  }

  void _handleScroll() {
    if (!_scrollController.hasClients) return;
    final pos = _scrollController.position;
    if (pos.maxScrollExtent - pos.pixels < 600) {
      final feed = ref.read(waveFeedControllerProvider);
      if (!feed.isSearchActive &&
          feed.activeTab == WaveFeedTab.wave &&
          feed.waveTracks.isNotEmpty &&
          !feed.isLoading &&
          !feed.isLoadingMoreWave) {
        ref.read(waveFeedControllerProvider.notifier).loadMoreWave();
      }
    }
  }

  @override
  void dispose() {
    _scrollController.removeListener(_handleScroll);
    _scrollController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final feed = ref.watch(waveFeedControllerProvider);
    final feedNotifier = ref.read(waveFeedControllerProvider.notifier);
    final playerState = ref.watch(playerControllerProvider);
    final playerNotifier = ref.read(playerControllerProvider.notifier);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Моя волна'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 4),
            child: FilledButton.tonalIcon(
              key: const Key('wave-play-btn'),
              onPressed: feed.isLoading ? null : feedNotifier.playWave,
              icon: const Icon(Icons.play_arrow_rounded, size: 18),
              label: const Text('Играть'),
            ),
          ),
          IconButton(
            key: const Key('wave-appbar-refresh'),
            tooltip: 'Обновить треки',
            onPressed: feed.isLoading ? null : feedNotifier.refreshFeed,
            icon: feed.isLoading
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: CustomScrollView(
        controller: _scrollController,
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(14, 8, 14, 0),
            sliver: SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Multi-source search bar right at the top
                  TextField(
                    key: const Key('wave-search-field'),
                    controller: _searchController,
                    textInputAction: TextInputAction.search,
                    onSubmitted: feedNotifier.search,
                    decoration: InputDecoration(
                      hintText: 'Поиск треков по подключённым сервисам…',
                      prefixIcon: const Icon(Icons.search_rounded),
                      suffixIcon: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (_searchController.text.isNotEmpty ||
                              feed.isSearchActive)
                            IconButton(
                              tooltip: 'Очистить поиск',
                              onPressed: () {
                                _searchController.clear();
                                feedNotifier.clearSearch();
                                setState(() {});
                              },
                              icon: const Icon(Icons.close_rounded, size: 18),
                            ),
                          IconButton(
                            key: const Key('wave-search-submit'),
                            tooltip: 'Найти',
                            onPressed: () =>
                                feedNotifier.search(_searchController.text),
                            icon: const Icon(
                              Icons.arrow_forward_rounded,
                              size: 18,
                            ),
                          ),
                        ],
                      ),
                      filled: true,
                      fillColor: tokens.surface,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: BorderSide(color: tokens.borderSubtle),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: BorderSide(color: tokens.borderSubtle),
                      ),
                    ),
                    onChanged: (_) => setState(() {}),
                  ),

                  // Diagnostic error banner whenever any source fails
                  if (feed.errors.isNotEmpty) ...[
                    const SizedBox(height: 14),
                    Card(
                      key: const Key('wave-error-banner'),
                      color: Theme.of(
                        context,
                      ).colorScheme.error.withValues(alpha: 0.12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                        side: BorderSide(
                          color: Theme.of(
                            context,
                          ).colorScheme.error.withValues(alpha: 0.4),
                        ),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Icon(
                                  Icons.warning_amber_rounded,
                                  color: Theme.of(context).colorScheme.error,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    'Ошибка загрузки треков из источника',
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleMedium
                                        ?.copyWith(fontSize: 14),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            for (final err in feed.errors)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 4),
                                child: Text(
                                  '• $err',
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                              ),
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                OutlinedButton.icon(
                                  onPressed: () => context.push(AppRoutes.auth),
                                  icon: const Icon(Icons.key_rounded, size: 16),
                                  label: const Text('Переподключить'),
                                ),
                                OutlinedButton.icon(
                                  onPressed: () =>
                                      context.go(AppRoutes.settings),
                                  icon: const Icon(
                                    Icons.terminal_rounded,
                                    size: 16,
                                  ),
                                  label: const Text('Открыть логи'),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],

                  const SizedBox(height: 14),

                  if (feed.isSearchActive)
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Результаты поиска: «${feed.searchQuery}» (${feed.searchResults.length})',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                        ),
                        TextButton(
                          onPressed: () {
                            _searchController.clear();
                            feedNotifier.clearSearch();
                            setState(() {});
                          },
                          child: const Text('Закрыть'),
                        ),
                      ],
                    )
                  else
                    Wrap(
                      key: const Key('wave-tab-selector'),
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        ChoiceChip(
                          key: const Key('wave-tab-wave'),
                          avatar: const Icon(Icons.waves_rounded, size: 16),
                          label: Text('Волна (${feed.waveTracks.length})'),
                          selected: feed.activeTab == WaveFeedTab.wave,
                          onSelected: (_) =>
                              feedNotifier.setTab(WaveFeedTab.wave),
                        ),
                        ChoiceChip(
                          key: const Key('wave-tab-liked'),
                          avatar: const Icon(Icons.favorite_rounded, size: 16),
                          label: Text(
                            feed.isLoadingLiked
                                ? 'Любимые (${feed.likedTracks.length}…)'
                                : 'Любимые (${feed.likedTracks.length})',
                          ),
                          selected: feed.activeTab == WaveFeedTab.liked,
                          onSelected: (_) =>
                              feedNotifier.setTab(WaveFeedTab.liked),
                        ),
                        ChoiceChip(
                          key: const Key('wave-tab-playlists'),
                          avatar: const Icon(
                            Icons.playlist_play_rounded,
                            size: 16,
                          ),
                          label: Text('Плейлисты (${feed.playlists.length})'),
                          selected: feed.activeTab == WaveFeedTab.playlists,
                          onSelected: (_) =>
                              feedNotifier.setTab(WaveFeedTab.playlists),
                        ),
                      ],
                    ),

                  if (!feed.isSearchActive &&
                      feed.activeTab == WaveFeedTab.liked &&
                      feed.isLoadingLiked &&
                      feed.likedTracks.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          'Загружаются остальные любимые треки (${feed.likedTracks.length})…',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ],

                  if (!feed.isSearchActive &&
                      feed.activeTab == WaveFeedTab.playlists &&
                      feed.selectedPlaylist != null) ...[
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        IconButton(
                          tooltip: 'Назад к плейлистам',
                          onPressed: feedNotifier.closePlaylist,
                          icon: const Icon(Icons.arrow_back_rounded),
                        ),
                        Expanded(
                          child: Text(
                            '${feed.selectedPlaylist!.name} (${feed.selectedPlaylist!.tracks.length})',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                        ),
                        if (feed.selectedPlaylist!.source == 'custom')
                          IconButton(
                            key: const Key('playlist-delete-btn'),
                            tooltip: 'Удалить плейлист',
                            onPressed: () => feedNotifier.deletePlaylist(
                              feed.selectedPlaylist!,
                            ),
                            icon: const Icon(Icons.delete_outline_rounded),
                          ),
                        if (feed.selectedPlaylist!.tracks.isNotEmpty)
                          FilledButton.tonalIcon(
                            onPressed: () => playerNotifier.setQueueAndPlay(
                              feed.selectedPlaylist!.tracks,
                              startIndex: 0,
                            ),
                            icon: const Icon(
                              Icons.play_arrow_rounded,
                              size: 18,
                            ),
                            label: const Text('Играть'),
                          ),
                      ],
                    ),
                  ],

                  if (!feed.isSearchActive &&
                      feed.activeTab == WaveFeedTab.playlists &&
                      feed.selectedPlaylist == null) ...[
                    const SizedBox(height: 10),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: FilledButton.tonalIcon(
                        key: const Key('wave-create-playlist-btn'),
                        onPressed: () => showCreatePlaylistDialog(context, ref),
                        icon: const Icon(Icons.playlist_add_rounded),
                        label: const Text('Создать плейлист'),
                      ),
                    ),
                  ],

                  const SizedBox(height: 12),
                ],
              ),
            ),
          ),

          // Virtualized content slivers (60 FPS even for 5,000+ tracks!)
          ..._buildBodySlivers(
            context: context,
            feed: feed,
            feedNotifier: feedNotifier,
            playerState: playerState,
            playerNotifier: playerNotifier,
          ),

          const SliverToBoxAdapter(child: SizedBox(height: 24)),
        ],
      ),
    );
  }

  List<Widget> _buildBodySlivers({
    required BuildContext context,
    required WaveFeedState feed,
    required WaveFeedController feedNotifier,
    required PlayerUiState playerState,
    required PlayerController playerNotifier,
  }) {
    if (feed.isSearchActive) {
      if (feed.isSearching) {
        return const [
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.all(32),
              child: Center(child: CircularProgressIndicator()),
            ),
          ),
        ];
      }
      if (feed.searchResults.isEmpty) {
        return const [
          SliverPadding(
            padding: EdgeInsets.symmetric(horizontal: 20),
            sliver: SliverToBoxAdapter(
              child: _EmptyFeedCard(
                icon: Icons.search_off_rounded,
                title: 'Ничего не найдено',
                subtitle:
                    'Попробуйте другой запрос или проверьте подключение сервисов в Настройках.',
              ),
            ),
          ),
        ];
      }
      return [
        _buildTrackSliver(
          context: context,
          tracks: feed.searchResults,
          playerState: playerState,
          downloadingKeys: feed.downloadingTrackKeys,
          onTapTrack: (index) => playerNotifier.setQueueAndPlay(
            feed.searchResults,
            startIndex: index,
          ),
          onToggleLike: feedNotifier.toggleLike,
          onDownload: feedNotifier.downloadTrack,
        ),
      ];
    }

    if (feed.isLoading &&
        feed.waveTracks.isEmpty &&
        feed.likedTracks.isEmpty &&
        feed.playlists.isEmpty) {
      return const [
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.all(36),
            child: Center(child: CircularProgressIndicator()),
          ),
        ),
      ];
    }

    return switch (feed.activeTab) {
      WaveFeedTab.wave =>
        feed.waveTracks.isEmpty
            ? [
                SliverPadding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  sliver: SliverToBoxAdapter(
                    child: _EmptyFeedCard(
                      icon: Icons.waves_rounded,
                      title: 'Треки пока не загружены',
                      subtitle:
                          'Подключите Яндекс.Музыку, YouTube Music, Spotify '
                          'или добавьте локальную папку в Настройках.',
                      actionLabel: 'Открыть настройки сервисов',
                      onAction: () => context.go(AppRoutes.settings),
                    ),
                  ),
                ),
              ]
            : [
                _buildTrackSliver(
                  context: context,
                  tracks: feed.waveTracks,
                  playerState: playerState,
                  downloadingKeys: feed.downloadingTrackKeys,
                  onTapTrack: (index) => playerNotifier.setQueueAndPlay(
                    feed.waveTracks,
                    startIndex: index,
                  ),
                  onToggleLike: feedNotifier.toggleLike,
                  onDownload: feedNotifier.downloadTrack,
                ),
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
                  sliver: SliverToBoxAdapter(
                    child: Center(
                      child: OutlinedButton.icon(
                        key: const Key('wave-load-more-btn'),
                        onPressed: feed.isLoadingMoreWave
                            ? null
                            : feedNotifier.loadMoreWave,
                        icon: feed.isLoadingMoreWave
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Icon(Icons.add_rounded),
                        label: const Text('Загрузить ещё треков волны'),
                      ),
                    ),
                  ),
                ),
              ],
      WaveFeedTab.liked =>
        feed.likedTracks.isEmpty
            ? [
                SliverPadding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  sliver: SliverToBoxAdapter(
                    child: feed.isLoadingLiked
                        ? const Padding(
                            padding: EdgeInsets.all(32),
                            child: Center(child: CircularProgressIndicator()),
                          )
                        : _EmptyFeedCard(
                            icon: Icons.favorite_border_rounded,
                            title: 'Любимые треки не найдены',
                            subtitle:
                                'Подключите сервис в Настройках и нажмите «Обновить», '
                                'чтобы загрузить все ваши сохранённые лайки.',
                            actionLabel: 'Обновить',
                            onAction: feedNotifier.refreshFeed,
                          ),
                  ),
                ),
              ]
            : [
                _buildTrackSliver(
                  context: context,
                  tracks: feed.likedTracks,
                  playerState: playerState,
                  downloadingKeys: feed.downloadingTrackKeys,
                  onTapTrack: (index) => playerNotifier.setQueueAndPlay(
                    feed.likedTracks,
                    startIndex: index,
                  ),
                  onToggleLike: feedNotifier.toggleLike,
                  onDownload: feedNotifier.downloadTrack,
                ),
              ],
      WaveFeedTab.playlists => _buildPlaylistSlivers(
        context: context,
        feed: feed,
        feedNotifier: feedNotifier,
        playerState: playerState,
        playerNotifier: playerNotifier,
      ),
    };
  }

  List<Widget> _buildPlaylistSlivers({
    required BuildContext context,
    required WaveFeedState feed,
    required WaveFeedController feedNotifier,
    required PlayerUiState playerState,
    required PlayerController playerNotifier,
  }) {
    final tokens = context.tokens;

    if (feed.selectedPlaylist != null) {
      if (feed.isLoadingPlaylist) {
        return const [
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.all(32),
              child: Center(child: CircularProgressIndicator()),
            ),
          ),
        ];
      }
      if (feed.selectedPlaylist!.tracks.isEmpty) {
        return const [
          SliverPadding(
            padding: EdgeInsets.symmetric(horizontal: 20),
            sliver: SliverToBoxAdapter(
              child: _EmptyFeedCard(
                icon: Icons.playlist_remove_rounded,
                title: 'Плейлист пуст',
                subtitle: 'В этом плейлисте нет доступных аудиодорожек.',
              ),
            ),
          ),
        ];
      }
      return [
        _buildTrackSliver(
          context: context,
          tracks: feed.selectedPlaylist!.tracks,
          playerState: playerState,
          downloadingKeys: feed.downloadingTrackKeys,
          onTapTrack: (index) => playerNotifier.setQueueAndPlay(
            feed.selectedPlaylist!.tracks,
            startIndex: index,
          ),
          onToggleLike: feedNotifier.toggleLike,
          onDownload: feedNotifier.downloadTrack,
          onRemoveFromPlaylist: feed.selectedPlaylist!.source == 'custom'
              ? (track) => feedNotifier.removeTrackFromPlaylist(
                    feed.selectedPlaylist!,
                    track,
                  )
              : null,
        ),
      ];
    }

    if (feed.playlists.isEmpty) {
      return [
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          sliver: SliverToBoxAdapter(
            child: _EmptyFeedCard(
              icon: Icons.playlist_play_rounded,
              title: 'Плейлисты не найдены',
              subtitle:
                  'Создайте свой плейлист выше или подключите Яндекс.Музыку, Spotify / YouTube Music.',
              actionLabel: 'Создать плейлист',
              onAction: () => showCreatePlaylistDialog(context, ref),
            ),
          ),
        ),
      ];
    }

    return [
      SliverPadding(
        padding: const EdgeInsets.symmetric(horizontal: 14),
        sliver: SliverList.builder(
          itemCount: feed.playlists.length,
          itemBuilder: (context, index) {
            final pl = feed.playlists[index];
            return Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: HoverLiftCard(
                onTap: () => feedNotifier.openPlaylist(pl),
                child: ListTile(
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 2,
                  ),
                  leading: _TrackCover(
                    coverUrl: pl.coverUrl,
                    isCurrent: false,
                    isPlaying: false,
                    fallbackIcon: Icons.queue_music_rounded,
                  ),
                  title: Text(
                    pl.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(
                    pl.description?.isNotEmpty == true
                        ? pl.description!
                        : pl.source,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _SourceTag(source: pl.source),
                      const SizedBox(width: 4),
                      Icon(
                        Icons.chevron_right_rounded,
                        size: 18,
                        color: tokens.textSecondary,
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    ];
  }

  Widget _buildTrackSliver({
    required BuildContext context,
    required List<Track> tracks,
    required PlayerUiState playerState,
    required Set<String> downloadingKeys,
    required ValueChanged<int> onTapTrack,
    required ValueChanged<Track> onToggleLike,
    required ValueChanged<Track> onDownload,
    ValueChanged<Track>? onRemoveFromPlaylist,
  }) {
    return SliverPadding(
      padding: const EdgeInsets.symmetric(horizontal: 14),
      sliver: SliverList.builder(
        itemCount: tracks.length,
        itemBuilder: (context, index) {
          final track = tracks[index];
          return Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: _TrackCard(
              key: Key('wave-track-$index'),
              track: track,
              isCurrent: track.key == playerState.currentTrack?.key,
              isPlaying: playerState.isPlaying,
              isDownloading: downloadingKeys.contains(track.key),
              onTap: () => onTapTrack(index),
              onToggleLike: () => onToggleLike(track),
              onDownload: () => onDownload(track),
              onAddToPlaylist: () => showAddToPlaylistSheet(context, ref, track),
              onRemoveFromPlaylist: onRemoveFromPlaylist != null
                  ? () => onRemoveFromPlaylist(track)
                  : null,
            ),
          );
        },
      ),
    );
  }
}

class _TrackCard extends StatelessWidget {
  const _TrackCard({
    super.key,
    required this.track,
    required this.isCurrent,
    required this.isPlaying,
    required this.isDownloading,
    required this.onTap,
    required this.onToggleLike,
    required this.onDownload,
    required this.onAddToPlaylist,
    this.onRemoveFromPlaylist,
  });

  final Track track;
  final bool isCurrent;
  final bool isPlaying;
  final bool isDownloading;
  final VoidCallback onTap;
  final VoidCallback onToggleLike;
  final VoidCallback onDownload;
  final VoidCallback onAddToPlaylist;
  final VoidCallback? onRemoveFromPlaylist;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final isOffline =
        track.localPath != null && File(track.localPath!).existsSync();

    return HoverLiftCard(
      selected: isCurrent,
      onTap: onTap,
      borderRadius: 11,
      hoverScale: 1.004,
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 1),
        leading: _TrackCover(
          coverUrl: track.coverUrl,
          isCurrent: isCurrent,
          isPlaying: isPlaying,
        ),
        title: Text(
          track.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 13.5,
            color: isCurrent ? tokens.accent : tokens.textPrimary,
            fontWeight: isCurrent ? FontWeight.w700 : FontWeight.w500,
          ),
        ),
        subtitle: Text(
          [
            track.artist,
            if (track.album != null && track.album!.isNotEmpty) track.album!,
            if (track.durationMs != null && track.durationMs! > 0)
              _formatDuration(track.durationMs!),
          ].join(' • '),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 11.5),
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _SourceTag(source: track.source),
            IconButton(
              tooltip: 'Добавить в плейлист',
              visualDensity: VisualDensity.compact,
              constraints: const BoxConstraints.tightFor(width: 28, height: 28),
              padding: EdgeInsets.zero,
              onPressed: onAddToPlaylist,
              icon: Icon(
                Icons.playlist_add_rounded,
                size: 17,
                color: tokens.textSecondary,
              ),
            ),
            if (onRemoveFromPlaylist != null)
              IconButton(
                tooltip: 'Убрать из плейлиста',
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints.tightFor(
                  width: 28,
                  height: 28,
                ),
                padding: EdgeInsets.zero,
                onPressed: onRemoveFromPlaylist,
                icon: Icon(
                  Icons.close_rounded,
                  size: 16,
                  color: tokens.textSecondary,
                ),
              ),
            IconButton(
              tooltip: track.isLiked ? 'Убрать лайк' : 'Нравится',
              visualDensity: VisualDensity.compact,
              constraints: const BoxConstraints.tightFor(width: 30, height: 30),
              padding: EdgeInsets.zero,
              onPressed: onToggleLike,
              icon: AnimatedIconPop(
                child: Icon(
                  track.isLiked
                      ? Icons.favorite_rounded
                      : Icons.favorite_border_rounded,
                  key: ValueKey<bool>(track.isLiked),
                  size: 17,
                  color: track.isLiked ? tokens.accent : tokens.textSecondary,
                ),
              ),
            ),
            if (isDownloading)
              const SizedBox(
                width: 26,
                height: 26,
                child: Padding(
                  padding: EdgeInsets.all(5),
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              )
            else
              IconButton(
                tooltip: isOffline
                    ? 'Сохранено оффлайн'
                    : 'Скачать оффлайн + BPM',
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints.tightFor(
                  width: 30,
                  height: 30,
                ),
                padding: EdgeInsets.zero,
                onPressed: isOffline ? null : onDownload,
                icon: Icon(
                  isOffline
                      ? Icons.offline_pin_rounded
                      : Icons.download_for_offline_outlined,
                  size: 17,
                  color: isOffline
                      ? tokens.accentSecondary
                      : tokens.textSecondary,
                ),
              ),
          ],
        ),
      ),
    );
  }

  static String _formatDuration(int ms) {
    final totalSec = ms ~/ 1000;
    final min = totalSec ~/ 60;
    final sec = (totalSec % 60).toString().padLeft(2, '0');
    return '$min:$sec';
  }
}

class _TrackCover extends StatelessWidget {
  const _TrackCover({
    required this.coverUrl,
    required this.isCurrent,
    required this.isPlaying,
    this.fallbackIcon = Icons.music_note_rounded,
  });

  final String? coverUrl;
  final bool isCurrent;
  final bool isPlaying;
  final IconData fallbackIcon;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;

    Widget fallback() => AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      width: 38,
      height: 38,
      decoration: BoxDecoration(
        color: isCurrent ? tokens.accent : tokens.surfaceElevated,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Icon(
        isCurrent && isPlaying ? Icons.equalizer_rounded : fallbackIcon,
        color: isCurrent ? const Color(0xFF0E0F12) : tokens.textSecondary,
        size: 18,
      ),
    );

    if (coverUrl == null || coverUrl!.isEmpty) return fallback();

    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: SizedBox(
        width: 38,
        height: 38,
        child: Image.network(
          coverUrl!,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => fallback(),
        ),
      ),
    );
  }
}

class _SourceTag extends StatelessWidget {
  const _SourceTag({required this.source});

  final String source;

  @override
  Widget build(BuildContext context) {
    final color = switch (source) {
      'yandex' => const Color(0xFFFFD646),
      'youtube' => const Color(0xFFFF4E45),
      'spotify' => const Color(0xFF1ED760),
      'local' => const Color(0xFF64B5F6),
      'custom' => const Color(0xFFB388FF),
      _ => context.tokens.textSecondary,
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Text(
        source,
        style: TextStyle(
          color: color,
          fontSize: 10,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _EmptyFeedCard extends StatelessWidget {
  const _EmptyFeedCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    this.actionLabel,
    this.onAction,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 40, color: tokens.accent),
            const SizedBox(height: 12),
            Text(
              title,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 6),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall,
            ),
            if (actionLabel != null && onAction != null) ...[
              const SizedBox(height: 14),
              FilledButton.tonal(
                onPressed: onAction,
                child: Text(actionLabel!),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
