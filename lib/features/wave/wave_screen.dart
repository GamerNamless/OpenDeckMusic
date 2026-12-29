import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:opendeck_music_source_api/music_source_api.dart';

import '../../core/router/app_router.dart';
import '../../core/system/network_proxy_plugin.dart';
import '../../core/theme/app_theme.dart';
import '../../shared/widgets/artwork_cache.dart';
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
    final feed = ref.watch(waveFeedControllerProvider);
    final feedNotifier = ref.read(waveFeedControllerProvider.notifier);
    final playerSnap = ref.watch(
      playerControllerProvider.select(
        (s) => (currentTrackKey: s.currentTrack?.key, isPlaying: s.isPlaying),
      ),
    );
    final netPolicy = ref.watch(networkPolicyControllerProvider);
    final playerNotifier = ref.read(playerControllerProvider.notifier);

    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(title: const Text('Моя волна')),
      body: CustomScrollView(
        controller: _scrollController,
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(14, 8, 14, 0),
            sliver: SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (!feed.isSearchActive) ...[
                    _WaveHero(
                      trackCount: feed.waveTracks.length,
                      isLoading: feed.isLoading,
                      onPlay: feedNotifier.playWave,
                      onRefresh: feedNotifier.refreshFeed,
                    ),
                    const SizedBox(height: 12),
                  ],
                  // Multi-source Apple/One UI pill search bar right at the top
                  TextField(
                    key: const Key('wave-search-field'),
                    controller: _searchController,
                    textInputAction: TextInputAction.search,
                    onSubmitted: feedNotifier.search,
                    decoration: InputDecoration(
                      hintText: 'Поиск треков по подключённым сервисам…',
                      prefixIcon: const Icon(Icons.search_rounded),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(999),
                        borderSide: BorderSide(
                          color: context.tokens.borderSubtle,
                        ),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(999),
                        borderSide: BorderSide(
                          color: context.tokens.borderSubtle,
                        ),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(999),
                        borderSide: BorderSide(
                          color: context.tokens.accent,
                          width: 1.5,
                        ),
                      ),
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
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 18,
                        vertical: 13,
                      ),
                    ),
                    onChanged: (_) => setState(() {}),
                  ),

                  // Diagnostic error banner whenever any source fails
                  if (feed.errors.isNotEmpty) ...[
                    const SizedBox(height: 14),
                    Card(
                      key: const Key('wave-error-banner'),
                      color: Theme.of(context).colorScheme.error
                          .withValues(alpha: 0.12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                        side: BorderSide(
                          color: Theme.of(context).colorScheme.error
                              .withValues(alpha: 0.4),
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
                    _WaveTabs(feed: feed, onSelected: feedNotifier.setTab),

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
                            onPressed: () async {
                              final playlist = feed.selectedPlaylist!;
                              final confirmed =
                                  await confirmDeletePlaylistDialog(
                                    context,
                                    playlist,
                                  );
                              if (!confirmed || !mounted) return;
                              await feedNotifier.deletePlaylist(playlist);
                            },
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
            currentTrackKey: playerSnap.currentTrackKey,
            isPlaying: playerSnap.isPlaying,
            proxyUrl: netPolicy.proxyUrl,
            dataSaver: netPolicy.dataSaver,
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
    required String? currentTrackKey,
    required bool isPlaying,
    required String proxyUrl,
    required bool dataSaver,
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
                subtitle: 'Попробуйте другой запрос или проверьте подключение сервисов в Настройках.',
              ),
            ),
          ),
        ];
      }
      return [
        _buildTrackSliver(
          context: context,
          tracks: feed.searchResults,
          currentTrackKey: currentTrackKey,
          isPlaying: isPlaying,
          proxyUrl: proxyUrl,
          dataSaver: dataSaver,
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
                  currentTrackKey: currentTrackKey,
                  isPlaying: isPlaying,
                  proxyUrl: proxyUrl,
                  dataSaver: dataSaver,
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
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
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
                  currentTrackKey: currentTrackKey,
                  isPlaying: isPlaying,
                  proxyUrl: proxyUrl,
                  dataSaver: dataSaver,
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
        currentTrackKey: currentTrackKey,
        isPlaying: isPlaying,
        proxyUrl: proxyUrl,
        dataSaver: dataSaver,
        playerNotifier: playerNotifier,
      ),
    };
  }

  List<Widget> _buildPlaylistSlivers({
    required BuildContext context,
    required WaveFeedState feed,
    required WaveFeedController feedNotifier,
    required String? currentTrackKey,
    required bool isPlaying,
    required String proxyUrl,
    required bool dataSaver,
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
          currentTrackKey: currentTrackKey,
          isPlaying: isPlaying,
          proxyUrl: proxyUrl,
          dataSaver: dataSaver,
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
              subtitle: 'Создайте свой плейлист выше или подключите Яндекс.Музыку, Spotify / YouTube Music.',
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
                    proxyUrl: proxyUrl,
                    dataSaver: dataSaver,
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
    required String? currentTrackKey,
    required bool isPlaying,
    required String proxyUrl,
    required bool dataSaver,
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
              isCurrent: track.key == currentTrackKey,
              isPlaying: isPlaying,
              proxyUrl: proxyUrl,
              dataSaver: dataSaver,
              isDownloading: downloadingKeys.contains(track.key),
              onTap: () => onTapTrack(index),
              onToggleLike: () => onToggleLike(track),
              onDownload: () => onDownload(track),
              onAddToPlaylist: () =>
                  showAddToPlaylistSheet(context, ref, track),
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
    required this.proxyUrl,
    required this.dataSaver,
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
  final String proxyUrl;
  final bool dataSaver;
  final bool isDownloading;
  final VoidCallback onTap;
  final VoidCallback onToggleLike;
  final VoidCallback onDownload;
  final VoidCallback onAddToPlaylist;
  final VoidCallback? onRemoveFromPlaylist;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final isOffline = track.localPath != null && track.localPath!.isNotEmpty;

    return HoverLiftCard(
      selected: isCurrent,
      onTap: onTap,
      borderRadius: tokens.cardRadius,
      hoverScale: 1.004,
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
        leading: _TrackCover(
          coverUrl: track.coverUrl,
          isCurrent: isCurrent,
          isPlaying: isPlaying,
          proxyUrl: proxyUrl,
          dataSaver: dataSaver,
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
    required this.proxyUrl,
    required this.dataSaver,
    this.fallbackIcon = Icons.music_note_rounded,
  });

  final String? coverUrl;
  final bool isCurrent;
  final bool isPlaying;
  final String proxyUrl;
  final bool dataSaver;
  final IconData fallbackIcon;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;

    Widget fallback() => AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      width: 42,
      height: 42,
      decoration: BoxDecoration(
        color: isCurrent ? tokens.accent : tokens.surfaceElevated,
        borderRadius: BorderRadius.circular(11),
      ),
      child: Icon(
        isCurrent && isPlaying ? Icons.equalizer_rounded : fallbackIcon,
        color: isCurrent ? const Color(0xFF0E0F12) : tokens.textSecondary,
        size: 19,
      ),
    );

    if (coverUrl == null || coverUrl!.isEmpty) return fallback();

    return ClipRRect(
      borderRadius: BorderRadius.circular(11),
      child: SizedBox(
        width: 42,
        height: 42,
        child: CachedArtworkImage(
          url: coverUrl!,
          logicalSize: 44,
          proxyUrl: proxyUrl,
          dataSaver: dataSaver,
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
      'radio' => const Color(0xFF06B6D4),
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

class _WaveHero extends StatelessWidget {
  const _WaveHero({
    required this.trackCount,
    required this.isLoading,
    required this.onPlay,
    required this.onRefresh,
  });

  final int trackCount;
  final bool isLoading;
  final VoidCallback onPlay;
  final VoidCallback onRefresh;

  static String _greeting() {
    final hour = DateTime.now().hour;
    if (hour < 5) return 'Доброй ночи';
    if (hour < 12) return 'Доброе утро';
    if (hour < 18) return 'Добрый день';
    return 'Добрый вечер';
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final accent = tokens.accent;
    return Container(
      key: const Key('wave-hero-card'),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            accent.withValues(alpha: 0.24),
            tokens.accentSecondary.withValues(alpha: 0.10),
            tokens.surfaceGlass,
          ],
          stops: const [0.0, 0.48, 1.0],
        ),
        borderRadius: BorderRadius.circular(tokens.cardRadius + 10),
        border: Border.all(
          color: Color.lerp(
            accent.withValues(alpha: 0.36),
            Colors.white.withValues(alpha: 0.18),
            0.25,
          )!,
        ),
        boxShadow: [
          BoxShadow(
            color: accent.withValues(
              alpha: (0.12 * tokens.glowIntensity).clamp(0.0, 0.24),
            ),
            blurRadius: 40,
            offset: const Offset(0, 16),
          ),
        ],
      ),
      child: Stack(
        children: [
          Positioned(
            right: -24,
            top: -42,
            child: Icon(
              Icons.waves_rounded,
              size: 156,
              color: accent.withValues(alpha: 0.085),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 18, 18),
            child: Wrap(
              spacing: 18,
              runSpacing: 12,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 560),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'ПЕРСОНАЛЬНЫЙ ПОТОК',
                        style: Theme.of(context).textTheme.labelMedium
                            ?.copyWith(
                              color: accent,
                              fontSize: 9.5,
                              letterSpacing: 1.35,
                              fontWeight: FontWeight.w800,
                            ),
                      ),
                      const SizedBox(height: 5),
                      Text(
                        _greeting(),
                        style: Theme.of(context).textTheme.headlineMedium
                            ?.copyWith(
                              fontSize: 25,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -0.7,
                            ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        trackCount > 0
                            ? 'В твоей волне $trackCount треков. Нажми «Играть» — продолжим в том же настроении.'
                            : 'Один поток из всех подключённых сервисов — без рекламы и лишних переключений.',
                        style: Theme.of(context).textTheme.bodySmall
                            ?.copyWith(fontSize: 12, height: 1.35),
                      ),
                    ],
                  ),
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    FilledButton.icon(
                      key: const Key('wave-play-btn'),
                      onPressed: isLoading ? null : onPlay,
                      style: FilledButton.styleFrom(
                        backgroundColor: accent,
                        foregroundColor: const Color(0xFF101114),
                        elevation: 2,
                        shadowColor: accent.withValues(alpha: 0.5),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 18,
                          vertical: 13,
                        ),
                      ),
                      icon: const Icon(Icons.play_arrow_rounded, size: 20),
                      label: const Text('Играть'),
                    ),
                    const SizedBox(width: 8),
                    IconButton.filledTonal(
                      key: const Key('wave-appbar-refresh'),
                      tooltip: 'Обновить треки',
                      onPressed: isLoading ? null : onRefresh,
                      style: IconButton.styleFrom(
                        backgroundColor: tokens.surfaceElevated.withValues(
                          alpha: 0.78,
                        ),
                        foregroundColor: tokens.textPrimary,
                      ),
                      icon: isLoading
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.refresh_rounded, size: 20),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _WaveTabs extends StatelessWidget {
  const _WaveTabs({required this.feed, required this.onSelected});

  final WaveFeedState feed;
  final ValueChanged<WaveFeedTab> onSelected;

  @override
  Widget build(BuildContext context) {
    final tabs = WaveFeedTab.values;
    return AnimatedSlidingTabs(
      key: const Key('wave-tab-selector'),
      selectedIndex: tabs.indexOf(feed.activeTab),
      onSelected: (idx) => onSelected(tabs[idx]),
      items: [
        SlidingTabItem(
          key: const Key('wave-tab-wave'),
          icon: Icons.waves_rounded,
          label: 'Волна',
          badgeText: '${feed.waveTracks.length}',
        ),
        SlidingTabItem(
          key: const Key('wave-tab-liked'),
          icon: Icons.favorite_rounded,
          label: 'Любимые',
          badgeText: feed.isLoadingLiked
              ? '${feed.likedTracks.length}…'
              : '${feed.likedTracks.length}',
        ),
        SlidingTabItem(
          key: const Key('wave-tab-playlists'),
          icon: Icons.playlist_play_rounded,
          label: 'Плейлисты',
          badgeText: '${feed.playlists.length}',
        ),
      ],
    );
  }
}
