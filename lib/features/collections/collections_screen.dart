import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:opendeck_music_source_api/music_source_api.dart';

import '../../core/system/listening_stats_plugin.dart';
import '../../core/system/network_proxy_plugin.dart';
import '../../core/theme/app_theme.dart';
import '../../shared/widgets/artwork_cache.dart';
import '../../shared/widgets/smooth_animations.dart';
import '../library/library_controller.dart';
import '../player/player_controller.dart';
import '../wave/playlist_dialogs.dart';
import '../wave/playlist_preferences.dart';
import '../wave/wave_controller.dart';
import 'radio_stream_dialog.dart';

/// Dedicated "Коллекция" playlists gallery displaying all playlists across
/// Yandex, Spotify, YouTube Music, Local folders, and custom OpenDeck playlists
/// in a sleek responsive cover-art grid.
class CollectionsScreen extends ConsumerStatefulWidget {
  const CollectionsScreen({super.key});

  @override
  ConsumerState<CollectionsScreen> createState() => _CollectionsScreenState();
}

class _CollectionsScreenState extends ConsumerState<CollectionsScreen> {
  final TextEditingController _searchController = TextEditingController();
  String _search = '';
  String? _sourceFilter;
  bool _showHidden = false;
  bool _isCopying = false;

  Widget _smartPlaylistChip({
    required String label,
    required IconData icon,
    required List<Track> tracks,
    required ValueChanged<List<Track>> onOpen,
  }) {
    if (tracks.isEmpty) return const SizedBox.shrink();
    return ActionChip(
      visualDensity: VisualDensity.compact,
      avatar: Icon(icon, size: 15, color: context.tokens.accent),
      label: Text('$label (${tracks.length})'),
      onPressed: () => onOpen(tracks),
    );
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final feed = ref.watch(waveFeedControllerProvider);
    final feedNotifier = ref.read(waveFeedControllerProvider.notifier);
    final playerNotifier = ref.read(playerControllerProvider.notifier);
    final playerSnap = ref.watch(
      playerControllerProvider.select(
        (s) => (currentTrackKey: s.currentTrack?.key, isPlaying: s.isPlaying),
      ),
    );
    final netPolicy = ref.watch(networkPolicyControllerProvider);
    final hiddenPlaylists = ref.watch(hiddenPlaylistsProvider);
    final hiddenPlaylistsNotifier = ref.read(hiddenPlaylistsProvider.notifier);
    final allCachedTracks =
        ref.watch(libraryAllTracksProvider).value ?? const <Track>[];
    final statsState = ref.watch(listeningStatsControllerProvider);
    final selected = feed.selectedPlaylist;

    if (selected != null) {
      final selectedHidden = hiddenPlaylists.contains(selected.key);
      return _PlaylistDetailView(
        playlist: selected,
        isHidden: selectedHidden,
        isLoading: feed.isLoadingPlaylist,
        currentTrackKey: playerSnap.currentTrackKey,
        isPlaying: playerSnap.isPlaying,
        onBack: feedNotifier.closePlaylist,
        onPlayAll: selected.tracks.isNotEmpty
            ? () => playerNotifier.setQueueAndPlay(selected.tracks)
            : null,
        onPlayIndex: (idx) =>
            playerNotifier.setQueueAndPlay(selected.tracks, startIndex: idx),
        onToggleLike: feedNotifier.toggleLike,
        onRemoveTrack: selected.source == 'custom'
            ? (track) => feedNotifier.removeTrackFromPlaylist(selected, track)
            : null,
        onToggleHidden: selected.source == 'smart'
            ? null
            : () => selectedHidden
                  ? hiddenPlaylistsNotifier.show(selected.key)
                  : hiddenPlaylistsNotifier.hide(selected.key),
        onCopyToLocal: selected.tracks.isNotEmpty && !_isCopying
            ? () async {
                setState(() => _isCopying = true);
                try {
                  final copyName = '${selected.name} (копия)';
                  final created = await feedNotifier.createPlaylist(
                    name: copyName,
                    description: 'Перенесено из ${selected.source}',
                  );
                  if (created != null) {
                    await feedNotifier.addTracksToPlaylist(
                      created,
                      selected.tracks,
                    );
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(
                            'Создана локальная копия «$copyName» (${selected.tracks.length} тр.)',
                          ),
                        ),
                      );
                    }
                  }
                } finally {
                  if (mounted) setState(() => _isCopying = false);
                }
              }
            : null,
        onDeletePlaylist: selected.source == 'custom'
            ? () async {
                final confirmed = await confirmDeletePlaylistDialog(
                  context,
                  selected,
                );
                if (!confirmed) return;
                await feedNotifier.deletePlaylist(selected);
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text('Плейлист «${selected.name}» удалён'),
                    ),
                  );
                }
              }
            : null,
      );
    }

    final q = _search.trim().toLowerCase();
    final hiddenCount = feed.playlists
        .where((playlist) => hiddenPlaylists.contains(playlist.key))
        .length;
    final playlists = feed.playlists.where((pl) {
      final isHidden = hiddenPlaylists.contains(pl.key);
      if (_showHidden != isHidden) return false;
      if (_sourceFilter != null && pl.source != _sourceFilter) return false;
      if (q.isNotEmpty) {
        final hay = '${pl.name} ${pl.description ?? ''} ${pl.source}'
            .toLowerCase();
        if (!hay.contains(q)) return false;
      }
      return true;
    }).toList();

    Future<void> deletePlaylistWithConfirmation(Playlist playlist) async {
      final confirmed = await confirmDeletePlaylistDialog(context, playlist);
      if (!confirmed) return;
      await feedNotifier.deletePlaylist(playlist);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Плейлист «${playlist.name}» удалён')),
        );
      }
    }

    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        title: const Text('Коллекция'),
        actions: [
          IconButton(
            key: const Key('collections-add-radio-btn'),
            tooltip: 'Добавить радио / URL-поток',
            onPressed: () => showAddRadioStreamDialog(context, ref),
            icon: const Icon(Icons.radio_rounded, size: 20),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 4),
            child: FilledButton.tonalIcon(
              key: const Key('collections-create-playlist-btn'),
              onPressed: () => showCreatePlaylistDialog(context, ref),
              icon: const Icon(Icons.add_rounded, size: 18),
              label: const Text('Создать'),
            ),
          ),
          IconButton(
            key: const Key('collections-refresh-btn'),
            tooltip: 'Обновить плейлисты',
            onPressed: feed.isLoading ? null : feedNotifier.refreshFeed,
            icon: feed.isLoading
                ? const SizedBox(
                    width: 17,
                    height: 17,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.refresh_rounded, size: 20),
          ),
        ],
      ),
      body: CustomScrollView(
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(14, 8, 14, 10),
            sliver: SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    key: const Key('collections-search-field'),
                    controller: _searchController,
                    onChanged: (v) => setState(() => _search = v),
                    decoration: InputDecoration(
                      hintText: 'Поиск плейлистов по названию или источнику…',
                      prefixIcon: const Icon(Icons.search_rounded, size: 19),
                      suffixIcon: _search.isNotEmpty
                          ? IconButton(
                              tooltip: 'Очистить поиск',
                              onPressed: () {
                                _searchController.clear();
                                setState(() => _search = '');
                              },
                              icon: const Icon(Icons.close_rounded, size: 17),
                            )
                          : null,
                      filled: true,
                      fillColor: tokens.surfaceGlass,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 18,
                        vertical: 12,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(999),
                        borderSide: BorderSide(color: tokens.borderSubtle),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(999),
                        borderSide: BorderSide(color: tokens.borderSubtle),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(999),
                        borderSide: BorderSide(
                          color: tokens.accent,
                          width: 1.4,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        for (final src in const [
                          (null, 'Все плейлисты'),
                          ('custom', 'Мои'),
                          ('yandex', 'Яндекс'),
                          ('spotify', 'Spotify'),
                          ('youtube', 'YouTube'),
                          ('local', 'Локальные'),
                        ]) ...[
                          ChoiceChip(
                            key: Key('collections-src-${src.$1 ?? 'all'}'),
                            label: Text(src.$2),
                            selected: _sourceFilter == src.$1,
                            onSelected: (_) =>
                                setState(() => _sourceFilter = src.$1),
                          ),
                          const SizedBox(width: 6),
                        ],
                        const SizedBox(width: 2),
                        FilterChip(
                          key: const Key('collections-show-hidden'),
                          avatar: Icon(
                            _showHidden
                                ? Icons.visibility_rounded
                                : Icons.visibility_off_outlined,
                            size: 16,
                          ),
                          label: Text('Скрытые ($hiddenCount)'),
                          selected: _showHidden,
                          onSelected: (selected) =>
                              setState(() => _showHidden = selected),
                        ),
                        if (hiddenCount > 0) ...[
                          const SizedBox(width: 6),
                          ActionChip(
                            key: const Key('collections-unhide-all'),
                            avatar: const Icon(Icons.restore_rounded, size: 16),
                            label: const Text('Вернуть все'),
                            onPressed: hiddenPlaylistsNotifier.unhideAll,
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (allCachedTracks.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Builder(
                      builder: (context) {
                        final cachedByKey = <String, Track>{
                          for (final t in allCachedTracks) t.key: t,
                        };
                        final recentTracks = <Track>[];
                        final seenRecent = <String>{};
                        for (final h in statsState.recent) {
                          if (!seenRecent.add(h.trackKey)) continue;
                          final found = cachedByKey[h.trackKey];
                          if (found != null) recentTracks.add(found);
                        }
                        return SingleChildScrollView(
                          key: const Key('collections-smart-playlists'),
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            children: [
                              _smartPlaylistChip(
                                label: 'Тренировка (125+ BPM)',
                                icon: Icons.bolt_rounded,
                                tracks: allCachedTracks
                                    .where((t) => (t.bpm ?? 0) >= 125)
                                    .toList(),
                                onOpen: (items) => feedNotifier.openPlaylist(
                                  Playlist(
                                    id: 'smart_workout',
                                    source: 'smart',
                                    name: 'Тренировка (125+ BPM)',
                                    description: 'Умный плейлист по темпу',
                                    tracks: items,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                              _smartPlaylistChip(
                                label: 'Чилл (<95 BPM)',
                                icon: Icons.nightlight_round,
                                tracks: allCachedTracks
                                    .where(
                                      (t) =>
                                          t.bpm != null &&
                                          t.bpm! > 0 &&
                                          t.bpm! < 95,
                                    )
                                    .toList(),
                                onOpen: (items) => feedNotifier.openPlaylist(
                                  Playlist(
                                    id: 'smart_chill',
                                    source: 'smart',
                                    name: 'Чилл (<95 BPM)',
                                    description:
                                        'Умный плейлист спокойных треков',
                                    tracks: items,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                              _smartPlaylistChip(
                                label: 'Оффлайн',
                                icon: Icons.offline_pin_rounded,
                                tracks: allCachedTracks
                                    .where(
                                      (t) =>
                                          t.localPath != null &&
                                          t.localPath!.isNotEmpty,
                                    )
                                    .toList(),
                                onOpen: (items) => feedNotifier.openPlaylist(
                                  Playlist(
                                    id: 'smart_offline',
                                    source: 'smart',
                                    name: 'Оффлайн-треки',
                                    description:
                                        'Готовы к воспроизведению без сети',
                                    tracks: items,
                                  ),
                                ),
                              ),
                              if (recentTracks.isNotEmpty) ...[
                                const SizedBox(width: 6),
                                _smartPlaylistChip(
                                  label: 'Недавно слушали',
                                  icon: Icons.history_rounded,
                                  tracks: recentTracks,
                                  onOpen: (items) => feedNotifier.openPlaylist(
                                    Playlist(
                                      id: 'smart_recent',
                                      source: 'smart',
                                      name: 'Недавно слушали',
                                      description:
                                          'Локальная история прослушиваний',
                                      tracks: items,
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        );
                      },
                    ),
                  ],
                ],
              ),
            ),
          ),
          if (playlists.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 420),
                    child: Card(
                      child: Padding(
                        padding: const EdgeInsets.all(22),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.collections_bookmark_rounded,
                              size: 42,
                              color: tokens.accent,
                            ),
                            const SizedBox(height: 12),
                            Text(
                              _showHidden
                                  ? 'Скрытых плейлистов нет'
                                  : (_search.trim().isNotEmpty ||
                                        _sourceFilter != null)
                                  ? 'Плейлисты не найдены'
                                  : 'Ваша коллекция плейлистов',
                              textAlign: TextAlign.center,
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                            const SizedBox(height: 6),
                            Text(
                              _showHidden
                                  ? 'Скрытые карточки не удалены: их можно вернуть в коллекцию в любой момент.'
                                  : (_search.trim().isNotEmpty ||
                                        _sourceFilter != null)
                                  ? 'Попробуйте изменить запрос или сбросить фильтр источника.'
                                  : 'Создайте собственный мультисервисный плейлист или подключите Яндекс.Музыку, Spotify и YouTube Music.',
                              textAlign: TextAlign.center,
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                            const SizedBox(height: 14),
                            if (!_showHidden &&
                                (_search.trim().isNotEmpty ||
                                    _sourceFilter != null))
                              FilledButton.tonalIcon(
                                onPressed: () {
                                  _searchController.clear();
                                  setState(() {
                                    _search = '';
                                    _sourceFilter = null;
                                  });
                                },
                                icon: const Icon(Icons.filter_alt_off_outlined),
                                label: const Text('Сбросить фильтры'),
                              )
                            else
                              FilledButton.tonalIcon(
                                onPressed: () =>
                                    showCreatePlaylistDialog(context, ref),
                                icon: const Icon(Icons.playlist_add_rounded),
                                label: const Text('Создать плейлист'),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(14, 2, 14, 20),
              sliver: SliverGrid(
                gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: 210,
                  mainAxisSpacing: 12,
                  crossAxisSpacing: 12,
                  childAspectRatio: 0.78,
                ),
                delegate: SliverChildBuilderDelegate((context, index) {
                  final pl = playlists[index];
                  return _PlaylistGridCard(
                    key: Key('collection-card-${pl.key}'),
                    playlist: pl,
                    isHidden: hiddenPlaylists.contains(pl.key),
                    proxyUrl: netPolicy.proxyUrl,
                    dataSaver: netPolicy.dataSaver,
                    onOpen: () => feedNotifier.openPlaylist(pl),
                    onToggleHidden: () {
                      final isHidden = hiddenPlaylists.contains(pl.key);
                      if (isHidden) {
                        hiddenPlaylistsNotifier.show(pl.key);
                      } else {
                        hiddenPlaylistsNotifier.hide(pl.key);
                      }
                    },
                    onDelete: pl.source == 'custom'
                        ? () => deletePlaylistWithConfirmation(pl)
                        : null,
                  );
                }, childCount: playlists.length),
              ),
            ),
        ],
      ),
    );
  }
}

class _PlaylistGridCard extends StatefulWidget {
  const _PlaylistGridCard({
    super.key,
    required this.playlist,
    required this.isHidden,
    required this.proxyUrl,
    required this.dataSaver,
    required this.onOpen,
    required this.onToggleHidden,
    required this.onDelete,
  });

  final Playlist playlist;
  final bool isHidden;
  final String proxyUrl;
  final bool dataSaver;
  final VoidCallback onOpen;
  final VoidCallback onToggleHidden;
  final VoidCallback? onDelete;

  @override
  State<_PlaylistGridCard> createState() => _PlaylistGridCardState();
}

class _PlaylistGridCardState extends State<_PlaylistGridCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final pl = widget.playlist;
    final srcColor = _sourceColor(pl.source, tokens.accent);
    final seedHash = pl.name.hashCode.abs();
    final gradA = Color.lerp(
      srcColor,
      const Color(0xFF1A1E2E),
      0.55 + (seedHash % 20) / 100,
    )!;
    final gradB = Color.lerp(
      tokens.accentSecondary,
      const Color(0xFF10131F),
      0.72,
    )!;

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: HoverLiftCard(
        onTap: widget.onOpen,
        hoverScale: 1.018,
        padding: const EdgeInsets.all(10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (pl.coverUrl != null && pl.coverUrl!.isNotEmpty)
                      CachedArtworkImage(
                        url: pl.coverUrl!,
                        logicalSize: 190,
                        proxyUrl: widget.proxyUrl,
                        dataSaver: widget.dataSaver,
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => _GradientCover(
                          gradA: gradA,
                          gradB: gradB,
                          iconColor: srcColor,
                          isCustom: pl.source == 'custom',
                        ),
                      )
                    else
                      _GradientCover(
                        gradA: gradA,
                        gradB: gradB,
                        iconColor: srcColor,
                        isCustom: pl.source == 'custom',
                      ),
                    Positioned(
                      top: 6,
                      left: 6,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xCC0D0F16),
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(
                            color: srcColor.withValues(alpha: 0.6),
                          ),
                        ),
                        child: Text(
                          _sourceLabel(pl.source),
                          style: TextStyle(
                            fontSize: 9.5,
                            fontWeight: FontWeight.w700,
                            color: srcColor,
                          ),
                        ),
                      ),
                    ),
                    Positioned(
                      top: 4,
                      right: 4,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _PlaylistCardAction(
                            key: Key('collection-hide-${pl.key}'),
                            tooltip: widget.isHidden
                                ? 'Вернуть в коллекцию'
                                : 'Скрыть из коллекции',
                            icon: widget.isHidden
                                ? Icons.visibility_rounded
                                : Icons.visibility_off_outlined,
                            onTap: widget.onToggleHidden,
                          ),
                          if (widget.onDelete != null)
                            _PlaylistCardAction(
                              key: Key('collection-delete-${pl.key}'),
                              tooltip: 'Удалить локальный плейлист',
                              icon: Icons.delete_outline_rounded,
                              color: const Color(0xFFFF8A8A),
                              onTap: widget.onDelete!,
                            ),
                        ],
                      ),
                    ),
                    Positioned(
                      right: 8,
                      bottom: 8,
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 160),
                        curve: Curves.easeOutCubic,
                        width: _hovered ? 36 : 33,
                        height: _hovered ? 36 : 33,
                        decoration: BoxDecoration(
                          color: _hovered
                              ? tokens.accent
                              : tokens.accent.withValues(alpha: 0.88),
                          shape: BoxShape.circle,
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(
                                alpha: _hovered ? 0.45 : 0.30,
                              ),
                              blurRadius: _hovered ? 12 : 8,
                              offset: const Offset(0, 3),
                            ),
                          ],
                        ),
                        child: const Icon(
                          Icons.play_arrow_rounded,
                          color: Color(0xFF0E0F12),
                          size: 20,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              pl.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.titleMedium
                  ?.copyWith(fontSize: 13.5),
            ),
            const SizedBox(height: 2),
            Text(
              pl.description?.isNotEmpty == true
                  ? pl.description!
                  : pl.tracks.isNotEmpty
                  ? 'Треков: ${pl.tracks.length}'
                  : _sourceLabel(pl.source),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(fontSize: 11),
            ),
          ],
        ),
      ),
    );
  }
}

class _PlaylistCardAction extends StatelessWidget {
  const _PlaylistCardAction({
    super.key,
    required this.tooltip,
    required this.icon,
    required this.onTap,
    this.color = Colors.white,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback onTap;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: const Color(0xCC0D0F16),
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: SizedBox(
            width: 30,
            height: 30,
            child: Icon(icon, size: 16, color: color),
          ),
        ),
      ),
    );
  }
}

class _GradientCover extends StatelessWidget {
  const _GradientCover({
    required this.gradA,
    required this.gradB,
    required this.iconColor,
    required this.isCustom,
  });

  final Color gradA;
  final Color gradB;
  final Color iconColor;
  final bool isCustom;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [gradA, gradB],
        ),
      ),
      child: Center(
        child: Icon(
          isCustom ? Icons.auto_awesome_rounded : Icons.queue_music_rounded,
          size: 42,
          color: iconColor.withValues(alpha: 0.85),
        ),
      ),
    );
  }
}

class _PlaylistDetailView extends StatelessWidget {
  const _PlaylistDetailView({
    required this.playlist,
    required this.isHidden,
    required this.isLoading,
    required this.currentTrackKey,
    required this.isPlaying,
    required this.onBack,
    required this.onPlayAll,
    required this.onPlayIndex,
    required this.onToggleLike,
    required this.onToggleHidden,
    this.onCopyToLocal,
    this.onRemoveTrack,
    this.onDeletePlaylist,
  });

  final Playlist playlist;
  final bool isHidden;
  final bool isLoading;
  final String? currentTrackKey;
  final bool isPlaying;
  final VoidCallback onBack;
  final VoidCallback? onPlayAll;
  final ValueChanged<int> onPlayIndex;
  final ValueChanged<Track> onToggleLike;
  final VoidCallback? onToggleHidden;
  final VoidCallback? onCopyToLocal;
  final ValueChanged<Track>? onRemoveTrack;
  final VoidCallback? onDeletePlaylist;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Назад к коллекции',
          onPressed: onBack,
          icon: const Icon(Icons.arrow_back_rounded),
        ),
        title: Text(playlist.name, overflow: TextOverflow.ellipsis),
        actions: [
          if (onPlayAll != null)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: FilledButton.tonalIcon(
                onPressed: onPlayAll,
                icon: const Icon(Icons.play_arrow_rounded, size: 18),
                label: const Text('Играть все'),
              ),
            ),
          if (onCopyToLocal != null)
            IconButton(
              key: const Key('collection-detail-copy-local'),
              tooltip: 'Скопировать в свой плейлист',
              onPressed: onCopyToLocal,
              icon: const Icon(Icons.copy_all_rounded, size: 20),
            ),
          if (onToggleHidden != null)
            IconButton(
              key: const Key('collection-detail-hide'),
              tooltip: isHidden
                  ? 'Вернуть в коллекцию'
                  : 'Скрыть из коллекции',
              onPressed: onToggleHidden,
              icon: Icon(
                isHidden
                    ? Icons.visibility_rounded
                    : Icons.visibility_off_outlined,
                size: 20,
              ),
            ),
          if (onDeletePlaylist != null)
            IconButton(
              key: const Key('collection-detail-delete'),
              tooltip: 'Удалить плейлист',
              onPressed: onDeletePlaylist,
              icon: const Icon(Icons.delete_outline_rounded, size: 20),
            ),
        ],
      ),
      body: isLoading
          ? const Center(child: CircularProgressIndicator())
          : playlist.tracks.isEmpty
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  'В этом плейлисте пока нет треков.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            )
          : ListView.separated(
              padding: const EdgeInsets.all(14),
              itemCount: playlist.tracks.length,
              separatorBuilder: (_, _) => const SizedBox(height: 6),
              itemBuilder: (context, index) {
                final track = playlist.tracks[index];
                final isCurrent = track.key == currentTrackKey;
                return HoverLiftCard(
                  selected: isCurrent,
                  onTap: () => onPlayIndex(index),
                  child: ListTile(
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 2,
                    ),
                    leading: CircleAvatar(
                      radius: 17,
                      backgroundColor: isCurrent
                          ? tokens.accent
                          : tokens.surfaceElevated,
                      foregroundColor: isCurrent
                          ? const Color(0xFF0E0F12)
                          : tokens.textSecondary,
                      child: isCurrent && isPlaying
                          ? const Icon(Icons.equalizer_rounded, size: 17)
                          : Text(
                              '${index + 1}',
                              style: const TextStyle(fontSize: 11),
                            ),
                    ),
                    title: Text(
                      track.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13.5,
                        color: isCurrent ? tokens.accent : tokens.textPrimary,
                        fontWeight: isCurrent
                            ? FontWeight.w700
                            : FontWeight.w500,
                      ),
                    ),
                    subtitle: Text(
                      track.artist,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 11.5),
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          onPressed: () => onToggleLike(track),
                          icon: Icon(
                            track.isLiked
                                ? Icons.favorite_rounded
                                : Icons.favorite_border_rounded,
                            size: 17,
                            color: track.isLiked
                                ? tokens.accent
                                : tokens.textSecondary,
                          ),
                        ),
                        if (onRemoveTrack != null)
                          IconButton(
                            tooltip: 'Убрать из плейлиста',
                            visualDensity: VisualDensity.compact,
                            onPressed: () => onRemoveTrack!(track),
                            icon: const Icon(Icons.close_rounded, size: 17),
                          ),
                      ],
                    ),
                  ),
                );
              },
            ),
    );
  }
}

Color _sourceColor(String source, Color fallback) => switch (source) {
  'yandex' => const Color(0xFFFFD646),
  'spotify' => const Color(0xFF1ED760),
  'youtube' => const Color(0xFFFF4E45),
  'local' => const Color(0xFF38BDF8),
  'custom' => const Color(0xFFB388FF),
  'radio' => const Color(0xFF06B6D4),
  _ => fallback,
};

String _sourceLabel(String source) => switch (source) {
  'yandex' => 'Яндекс',
  'spotify' => 'Spotify',
  'youtube' => 'YouTube',
  'local' => 'Локально',
  'custom' => 'Мой',
  'radio' => 'Радио',
  _ => source,
};
