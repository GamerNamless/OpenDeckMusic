import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:opendeck_music_source_api/music_source_api.dart';

import '../../core/system/cache_manager_plugin.dart';
import '../../core/system/network_proxy_plugin.dart';
import '../../core/theme/app_theme.dart';
import '../../domain/audio/offline_cache_policy.dart';
import '../../shared/widgets/artwork_cache.dart';
import '../../shared/widgets/smooth_animations.dart';
import '../player/player_controller.dart';
import '../wave/playlist_dialogs.dart';
import 'library_controller.dart';

class LibraryScreen extends ConsumerStatefulWidget {
  const LibraryScreen({super.key});

  @override
  ConsumerState<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends ConsumerState<LibraryScreen> {
  final TextEditingController _searchController = TextEditingController();

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  int _activeFilterCount(LibraryFilterState f) {
    var count = 0;
    if (f.offlineOnly) count++;
    if (f.likedOnly) count++;
    if (f.selectedSource != null) count++;
    if (f.selectedTag != null) count++;
    if (f.bpmFilterEnabled) count++;
    return count;
  }

  void _openFiltersMenu(
    BuildContext context, {
    required int offlineCount,
    required int totalTracks,
    required int artistsCount,
  }) {
    final isDesktop = MediaQuery.sizeOf(context).width >= 760;
    if (isDesktop) {
      showDialog<void>(
        context: context,
        builder: (ctx) => Dialog(
          backgroundColor: context.tokens.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(context.tokens.cardRadius + 4),
            side: BorderSide(color: context.tokens.borderSubtle),
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480, maxHeight: 620),
            child: _LibraryFiltersMenuContent(
              offlineCount: offlineCount,
              totalTracks: totalTracks,
              artistsCount: artistsCount,
            ),
          ),
        ),
      );
      return;
    }

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: context.tokens.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.72,
        minChildSize: 0.45,
        maxChildSize: 0.92,
        builder: (_, scrollController) => _LibraryFiltersMenuContent(
          offlineCount: offlineCount,
          totalTracks: totalTracks,
          artistsCount: artistsCount,
          scrollController: scrollController,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<String>(libraryFilterProvider.select((f) => f.query), (
      prev,
      next,
    ) {
      if (next.isEmpty && _searchController.text.isNotEmpty) {
        _searchController.clear();
        setState(() {});
      }
    });

    final tokens = context.tokens;
    final filter = ref.watch(libraryFilterProvider);
    final filterNotifier = ref.read(libraryFilterProvider.notifier);
    final tracksAsync = ref.watch(libraryTracksProvider);
    final allTracks =
        ref.watch(libraryAllTracksProvider).value ?? const <Track>[];
    final netPolicy = ref.watch(networkPolicyControllerProvider);

    final offlineCount = allTracks
        .where((t) => t.localPath != null && t.localPath!.isNotEmpty)
        .length;
    final artistsCount = allTracks.map((t) => t.artist).toSet().length;
    final activeCount = _activeFilterCount(filter);

    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Медиатека'),
            if (allTracks.isNotEmpty)
              Text(
                'Треков: ${allTracks.length} • Артистов: $artistsCount • Оффлайн: $offlineCount',
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(fontSize: 11, color: tokens.textSecondary),
              ),
          ],
        ),
        actions: [
          PopupMenuButton<LibrarySortMode>(
            key: const Key('library-sort-menu'),
            tooltip: 'Сортировка',
            initialValue: filter.sortMode,
            onSelected: filterNotifier.setSortMode,
            itemBuilder: (_) => [
              for (final mode in LibrarySortMode.values)
                PopupMenuItem<LibrarySortMode>(
                  value: mode,
                  child: Row(
                    children: [
                      if (filter.sortMode == mode)
                        Icon(
                          Icons.check_rounded,
                          size: 16,
                          color: tokens.accent,
                        )
                      else
                        const SizedBox(width: 16),
                      const SizedBox(width: 8),
                      Text(mode.label),
                    ],
                  ),
                ),
            ],
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.sort_rounded, size: 18),
                  const SizedBox(width: 4),
                  Text(
                    filter.sortMode.label,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          ),
          if (filter.hasActiveFilters)
            IconButton(
              key: const Key('library-clear-filters'),
              tooltip: 'Сбросить все фильтры',
              onPressed: () {
                _searchController.clear();
                filterNotifier.clearFilters();
                setState(() {});
              },
              icon: const Icon(Icons.filter_alt_off_outlined, size: 19),
            ),
        ],
      ),
      body: Column(
        children: [
          // Compact single-row Search + 3-lines Filters menu button (never blocks scrolling!)
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 8, 14, 6),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    key: const Key('library-search-field'),
                    controller: _searchController,
                    onChanged: (v) {
                      filterNotifier.setQuery(v);
                      setState(() {});
                    },
                    decoration: InputDecoration(
                      isDense: true,
                      hintText: 'Поиск по трекам, артистам, тегам, году…',
                      prefixIcon: const Icon(Icons.search_rounded, size: 19),
                      suffixIcon: _searchController.text.isNotEmpty
                          ? IconButton(
                              tooltip: 'Очистить поиск',
                              onPressed: () {
                                _searchController.clear();
                                filterNotifier.setQuery('');
                                setState(() {});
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
                ),
                const SizedBox(width: 8),
                FilledButton.tonalIcon(
                  key: const Key('library-filters-menu-btn'),
                  onPressed: () => _openFiltersMenu(
                    context,
                    offlineCount: offlineCount,
                    totalTracks: allTracks.length,
                    artistsCount: artistsCount,
                  ),
                  style: FilledButton.styleFrom(
                    backgroundColor: activeCount > 0
                        ? tokens.accent.withValues(alpha: 0.22)
                        : tokens.surfaceElevated,
                    foregroundColor: activeCount > 0
                        ? tokens.accent
                        : tokens.textPrimary,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(999),
                      side: BorderSide(
                        color: activeCount > 0
                            ? tokens.accent.withValues(alpha: 0.65)
                            : tokens.borderSubtle,
                      ),
                    ),
                  ),
                  icon: const Icon(Icons.menu_rounded, size: 19),
                  label: Text(
                    activeCount > 0 ? 'Фильтры ($activeCount)' : 'Фильтры',
                  ),
                ),
              ],
            ),
          ),

          // Compact 1-line active filter summary strip (only visible when filters are active!)
          if (activeCount > 0)
            SizedBox(
              height: 36,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                children: [
                  if (filter.offlineOnly)
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: InputChip(
                        visualDensity: VisualDensity.compact,
                        label: const Text('Оффлайн'),
                        onDeleted: () => filterNotifier.setOfflineOnly(false),
                      ),
                    ),
                  if (filter.likedOnly)
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: InputChip(
                        visualDensity: VisualDensity.compact,
                        label: const Text('Любимые'),
                        onDeleted: () => filterNotifier.setLikedOnly(false),
                      ),
                    ),
                  if (filter.selectedSource != null)
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: InputChip(
                        visualDensity: VisualDensity.compact,
                        label: Text('Источник: ${filter.selectedSource}'),
                        onDeleted: () => filterNotifier.setSource(null),
                      ),
                    ),
                  if (filter.selectedTag != null)
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: InputChip(
                        visualDensity: VisualDensity.compact,
                        label: Text('#${filter.selectedTag}'),
                        onDeleted: () => filterNotifier.setTag(null),
                      ),
                    ),
                  if (filter.bpmFilterEnabled)
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: InputChip(
                        visualDensity: VisualDensity.compact,
                        label: Text(
                          'BPM: ${filter.minBpm.round()}–${filter.maxBpm.round()}',
                        ),
                        onDeleted: () => filterNotifier.toggleBpmFilter(false),
                      ),
                    ),
                ],
              ),
            ),

          Expanded(
            child: tracksAsync.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (error, _) => Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text('Ошибка загрузки медиатеки: $error'),
                ),
              ),
              data: (tracks) {
                if (tracks.isEmpty) {
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 420),
                        child: Card(
                          child: Padding(
                            padding: const EdgeInsets.all(20),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.library_music_rounded,
                                  size: 40,
                                  color: tokens.accent,
                                ),
                                const SizedBox(height: 12),
                                Text(
                                  filter.hasActiveFilters
                                      ? 'По заданному фильтру треки не найдены'
                                      : 'Локальная медиатека и фильтр BPM',
                                  textAlign: TextAlign.center,
                                  style: Theme.of(context)
                                      .textTheme
                                      .titleMedium,
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  'Скачивайте треки в оффлайн-кэш или загружайте любимые — '
                                  'OpenDeck собирает жанры, годы, теги и BPM через Rust DSP.',
                                  textAlign: TextAlign.center,
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                                if (filter.hasActiveFilters) ...[
                                  const SizedBox(height: 10),
                                  FilledButton.tonal(
                                    onPressed: () {
                _searchController.clear();
                filterNotifier.clearFilters();
                setState(() {});
              },
                                    child: const Text('Сбросить фильтры'),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  );
                }

                return ListView.separated(
                  padding: const EdgeInsets.fromLTRB(14, 4, 14, 16),
                  itemCount: tracks.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 6),
                  itemBuilder: (context, index) {
                    final track = tracks[index];
                    final isOfflineReady =
                        track.localPath != null && track.localPath!.isNotEmpty;

                    return HoverLiftCard(
                      borderRadius: tokens.cardRadius,
                      hoverScale: 1.004,
                      onTap: () {
                        ref
                            .read(playerControllerProvider.notifier)
                            .setQueueAndPlay(tracks, startIndex: index);
                      },
                      child: ListTile(
                        key: Key('library-track-${track.sourceId}'),
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 2,
                        ),
                        leading: _LibraryArt(
                          coverUrl: track.coverUrl,
                          isOffline: isOfflineReady,
                          proxyUrl: netPolicy.proxyUrl,
                          dataSaver: netPolicy.dataSaver,
                        ),
                        title: Text(
                          track.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        subtitle: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              [
                                track.artist,
                                track.source,
                                if (track.year != null) '${track.year}',
                                if (track.label != null) track.label!,
                              ].join(' • '),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 11.5),
                            ),
                            if (tokens.showTrackTags &&
                                track.effectiveTags.isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.only(top: 2),
                                child: Text(
                                  track.effectiveTags
                                      .take(4)
                                      .map((t) => '#$t')
                                      .join('  '),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    color: tokens.accent.withValues(
                                      alpha: 0.85,
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (track.bpm != null)
                              Chip(
                                visualDensity: VisualDensity.compact,
                                label: Text('${track.bpm!.round()} BPM'),
                              ),
                            IconButton(
                              tooltip: 'Добавить в плейлист',
                              visualDensity: VisualDensity.compact,
                              constraints: const BoxConstraints.tightFor(
                                width: 30,
                                height: 30,
                              ),
                              padding: EdgeInsets.zero,
                              onPressed: () =>
                                  showAddToPlaylistSheet(context, ref, track),
                              icon: const Icon(
                                Icons.playlist_add_rounded,
                                size: 17,
                              ),
                            ),
                            IconButton(
                              key: Key('library-meta-${track.sourceId}'),
                              tooltip: 'Метаданные и теги',
                              visualDensity: VisualDensity.compact,
                              constraints: const BoxConstraints.tightFor(
                                width: 30,
                                height: 30,
                              ),
                              padding: EdgeInsets.zero,
                              onPressed: () =>
                                  _showTrackMetadataSheet(context, ref, track),
                              icon: const Icon(Icons.sell_outlined, size: 16),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  void _showTrackMetadataSheet(
    BuildContext context,
    WidgetRef ref,
    Track track,
  ) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: context.tokens.surface,
      isScrollControlled: true,
      builder: (_) => _TrackMetadataSheet(track: track),
    );
  }
}

class _LibraryArt extends StatelessWidget {
  const _LibraryArt({
    required this.coverUrl,
    required this.isOffline,
    required this.proxyUrl,
    required this.dataSaver,
  });

  final String? coverUrl;
  final bool isOffline;
  final String proxyUrl;
  final bool dataSaver;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    Widget fallback() => Container(
      width: 38,
      height: 38,
      decoration: BoxDecoration(
        color: tokens.surfaceElevated,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Icon(
        isOffline ? Icons.offline_pin_rounded : Icons.music_note_rounded,
        size: 18,
        color: isOffline ? tokens.accentSecondary : tokens.accent,
      ),
    );

    if (coverUrl == null || coverUrl!.isEmpty) return fallback();
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: SizedBox(
        width: 38,
        height: 38,
        child: CachedArtworkImage(
          url: coverUrl!,
          logicalSize: 38,
          proxyUrl: proxyUrl,
          dataSaver: dataSaver,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => fallback(),
        ),
      ),
    );
  }
}

class _TrackMetadataSheet extends ConsumerStatefulWidget {
  const _TrackMetadataSheet({required this.track});

  final Track track;

  @override
  ConsumerState<_TrackMetadataSheet> createState() =>
      _TrackMetadataSheetState();
}

class _TrackMetadataSheetState extends ConsumerState<_TrackMetadataSheet> {
  late List<String> _tags;
  final TextEditingController _tagCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _tags = List<String>.from(widget.track.tags);
  }

  @override
  void dispose() {
    _tagCtrl.dispose();
    super.dispose();
  }

  Future<void> _addTag() async {
    final clean = _tagCtrl.text.trim().toLowerCase().replaceAll('#', '');
    if (clean.isEmpty || _tags.contains(clean)) return;
    setState(() {
      _tags = [..._tags, clean];
      _tagCtrl.clear();
    });
    await saveCustomTagsForTrack(ref, widget.track, _tags);
  }

  Future<void> _removeTag(String tag) async {
    setState(() => _tags = _tags.where((t) => t != tag).toList());
    await saveCustomTagsForTrack(ref, widget.track, _tags);
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.track;
    final tokens = context.tokens;

    return Padding(
      padding: EdgeInsets.fromLTRB(
        18,
        16,
        18,
        MediaQuery.viewInsetsOf(context).bottom + 20,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(t.title, style: Theme.of(context).textTheme.titleMedium),
          Text(
            '${t.artist}${t.album != null ? ' • ${t.album}' : ''}',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              Chip(label: Text('Источник: ${t.source}')),
              if (t.year != null) Chip(label: Text('Год: ${t.year}')),
              if (t.bpm != null) Chip(label: Text('BPM: ${t.bpm!.round()}')),
              if (t.label != null) Chip(label: Text('Лейбл: ${t.label}')),
              if (t.bitrateKbps != null)
                Chip(label: Text('${t.bitrateKbps} kbps')),
              if (t.explicit) const Chip(label: Text('Explicit')),
            ],
          ),
          if (OfflineCachePolicy.isValidAudioFile(t.localPath)) ...[
            const SizedBox(height: 8),
            Consumer(
              builder: (context, ref, _) {
                final pinned = ref
                    .watch(cacheManagerControllerProvider)
                    .pinnedTrackKeys
                    .contains(t.key);
                return SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text(
                    'Закрепить оффлайн (защита от очистки)',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                  ),
                  subtitle: const Text(
                    'Менеджер кэша никогда не удалит этот трек автоматически',
                  ),
                  value: pinned,
                  onChanged: (_) => ref
                      .read(cacheManagerControllerProvider.notifier)
                      .togglePin(t.key),
                );
              },
            ),
          ],
          const SizedBox(height: 12),
          Text('Теги трека', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final tag in _tags)
                InputChip(
                  label: Text('#$tag'),
                  onDeleted: () => _removeTag(tag),
                ),
              for (final autoTag in t.effectiveTags.where(
                (a) => !_tags.contains(a),
              ))
                Chip(
                  backgroundColor: tokens.surfaceElevated,
                  label: Text('#$autoTag (авто)'),
                ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: TextField(
                  key: const Key('metadata-add-tag-field'),
                  controller: _tagCtrl,
                  decoration: const InputDecoration(
                    hintText: 'Добавить свой тег (например: для стрима)…',
                    border: OutlineInputBorder(),
                  ),
                  onSubmitted: (_) => _addTag(),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton(
                key: const Key('metadata-add-tag-btn'),
                onPressed: _addTag,
                child: const Text('Добавить'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Structured 3-lines Filter Menu with collapsible sub-sections (подпункты)
/// shared between Android (BottomSheet) and Desktop (Dialog).
class _LibraryFiltersMenuContent extends ConsumerStatefulWidget {
  const _LibraryFiltersMenuContent({
    required this.offlineCount,
    required this.totalTracks,
    required this.artistsCount,
    this.scrollController,
  });

  final int offlineCount;
  final int totalTracks;
  final int artistsCount;
  final ScrollController? scrollController;

  @override
  ConsumerState<_LibraryFiltersMenuContent> createState() =>
      _LibraryFiltersMenuContentState();
}

class _LibraryFiltersMenuContentState
    extends ConsumerState<_LibraryFiltersMenuContent> {
  bool _expandStatus = true;
  bool _expandSources = true;
  bool _expandBpm = true;
  bool _expandTags = true;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final filter = ref.watch(libraryFilterProvider);
    final filterNotifier = ref.read(libraryFilterProvider.notifier);
    final tagCounts = ref.watch(libraryTagCountsProvider);
    final filteredCount = ref.watch(libraryTracksProvider).value?.length;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 14, 10, 10),
          child: Row(
            children: [
              Icon(Icons.menu_rounded, color: tokens.accent, size: 22),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Фильтры медиатеки',
                      style: Theme.of(context).textTheme.titleMedium
                          ?.copyWith(fontWeight: FontWeight.w700),
                    ),
                    Text(
                      'Треков: ${widget.totalTracks} • Артистов: ${widget.artistsCount}',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              if (filter.hasActiveFilters)
                TextButton(
                  onPressed: filterNotifier.clearFilters,
                  child: const Text('Сбросить'),
                ),
              IconButton(
                tooltip: 'Закрыть',
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.close_rounded),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: ListView(
            controller: widget.scrollController,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            children: [
              // Подпункт 1: Статус
              _FilterSubSection(
                key: const Key('filter-sub-status'),
                icon: Icons.check_circle_outline_rounded,
                title: 'Статус и наличие',
                badge:
                    (filter.offlineOnly ? 1 : 0) + (filter.likedOnly ? 1 : 0),
                initiallyExpanded: _expandStatus,
                onExpansionChanged: (v) => setState(() => _expandStatus = v),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilterChip(
                      key: const Key('library-filter-offline'),
                      avatar: const Icon(Icons.offline_pin_outlined, size: 15),
                      label: Text('Оффлайн (${widget.offlineCount})'),
                      selected: filter.offlineOnly,
                      onSelected: filterNotifier.setOfflineOnly,
                    ),
                    FilterChip(
                      key: const Key('library-filter-liked'),
                      avatar: const Icon(
                        Icons.favorite_outline_rounded,
                        size: 15,
                      ),
                      label: const Text('Любимые'),
                      selected: filter.likedOnly,
                      onSelected: filterNotifier.setLikedOnly,
                    ),
                  ],
                ),
              ),

              // Подпункт 2: Источники
              _FilterSubSection(
                key: const Key('filter-sub-sources'),
                icon: Icons.hub_outlined,
                title: 'Источники музыки',
                badge: filter.selectedSource != null ? 1 : 0,
                initiallyExpanded: _expandSources,
                onExpansionChanged: (v) => setState(() => _expandSources = v),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final src in const [
                      (null, 'Все источники'),
                      ('yandex', 'Яндекс'),
                      ('spotify', 'Spotify'),
                      ('youtube', 'YouTube'),
                      ('local', 'Локальные'),
                    ])
                      ChoiceChip(
                        key: Key('library-src-${src.$1 ?? 'all'}'),
                        label: Text(src.$2),
                        selected: filter.selectedSource == src.$1,
                        onSelected: (_) => filterNotifier.setSource(src.$1),
                      ),
                  ],
                ),
              ),

              // Подпункт 3: Ритм (BPM)
              _FilterSubSection(
                key: const Key('filter-sub-bpm'),
                icon: Icons.speed_rounded,
                title: filter.bpmFilterEnabled
                    ? 'Ритм BPM (${filter.minBpm.round()}–${filter.maxBpm.round()})'
                    : 'Ритм и темп (BPM)',
                badge: filter.bpmFilterEnabled ? 1 : 0,
                initiallyExpanded: _expandBpm,
                onExpansionChanged: (v) => setState(() => _expandBpm = v),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            filter.bpmFilterEnabled
                                ? 'Активен диапазон: ${filter.minBpm.round()}–${filter.maxBpm.round()} BPM'
                                : 'Включить фильтр по темпу (BPM)',
                            key: const Key('library-bpm-label'),
                            style: Theme.of(context).textTheme.bodyMedium,
                          ),
                        ),
                        Switch(
                          key: const Key('library-bpm-switch'),
                          value: filter.bpmFilterEnabled,
                          onChanged: filterNotifier.toggleBpmFilter,
                        ),
                      ],
                    ),
                    if (filter.bpmFilterEnabled) ...[
                      RangeSlider(
                        key: const Key('library-bpm-slider'),
                        min: 60,
                        max: 200,
                        divisions: 28,
                        values: RangeValues(filter.minBpm, filter.maxBpm),
                        labels: RangeLabels(
                          '${filter.minBpm.round()}',
                          '${filter.maxBpm.round()}',
                        ),
                        onChanged: (values) => filterNotifier.setBpmRange(
                          values.start,
                          values.end,
                        ),
                      ),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          ActionChip(
                            visualDensity: VisualDensity.compact,
                            label: const Text('Чилл 60–95'),
                            onPressed: () =>
                                filterNotifier.applyBpmMood(60, 95),
                          ),
                          ActionChip(
                            visualDensity: VisualDensity.compact,
                            label: const Text('Ритм 95–130'),
                            onPressed: () =>
                                filterNotifier.applyBpmMood(95, 130),
                          ),
                          ActionChip(
                            visualDensity: VisualDensity.compact,
                            label: const Text('Драйв 130–200'),
                            onPressed: () =>
                                filterNotifier.applyBpmMood(130, 200),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),

              // Подпункт 4: Теги и жанры
              if (tagCounts.isNotEmpty)
                _FilterSubSection(
                  key: const Key('filter-sub-tags'),
                  icon: Icons.tag_rounded,
                  title: 'Теги и жанры (${tagCounts.length})',
                  badge: filter.selectedTag != null ? 1 : 0,
                  initiallyExpanded: _expandTags,
                  onExpansionChanged: (v) => setState(() => _expandTags = v),
                  child: Wrap(
                    key: const Key('library-tag-cloud'),
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final entry in tagCounts.take(40))
                        ChoiceChip(
                          key: Key('library-tag-${entry.key}'),
                          visualDensity: VisualDensity.compact,
                          label: Text('#${entry.key} (${entry.value})'),
                          selected: filter.selectedTag == entry.key,
                          onSelected: (_) => filterNotifier.setTag(
                            filter.selectedTag == entry.key ? null : entry.key,
                          ),
                        ),
                    ],
                  ),
                ),
            ],
          ),
        ),
        const Divider(height: 1),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
          child: Row(
            children: [
              Expanded(
                child: FilledButton(
                  key: const Key('library-filters-apply-btn'),
                  onPressed: () => Navigator.of(context).pop(),
                  child: Text(
                    filteredCount != null
                        ? 'Показать треки ($filteredCount)'
                        : 'Готово',
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _FilterSubSection extends StatelessWidget {
  const _FilterSubSection({
    super.key,
    required this.icon,
    required this.title,
    required this.child,
    this.badge = 0,
    this.initiallyExpanded = false,
    this.onExpansionChanged,
  });

  final IconData icon;
  final String title;
  final Widget child;
  final int badge;
  final bool initiallyExpanded;
  final ValueChanged<bool>? onExpansionChanged;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      clipBehavior: Clip.antiAlias,
      child: Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          initiallyExpanded: initiallyExpanded,
          onExpansionChanged: onExpansionChanged,
          tilePadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
          childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
          leading: Icon(icon, size: 19, color: tokens.accent),
          title: Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (badge > 0)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: tokens.accent.withValues(alpha: 0.2),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    '$badge',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: tokens.accent,
                    ),
                  ),
                ),
            ],
          ),
          children: [Align(alignment: Alignment.centerLeft, child: child)],
        ),
      ),
    );
  }
}
