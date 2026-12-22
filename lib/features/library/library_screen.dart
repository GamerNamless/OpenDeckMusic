import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:opendeck_music_source_api/music_source_api.dart';

import '../../core/theme/app_theme.dart';
import '../../shared/widgets/smooth_animations.dart';
import '../player/player_controller.dart';
import '../wave/playlist_dialogs.dart';
import 'library_controller.dart';

class LibraryScreen extends ConsumerWidget {
  const LibraryScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = context.tokens;
    final filter = ref.watch(libraryFilterProvider);
    final filterNotifier = ref.read(libraryFilterProvider.notifier);
    final tracksAsync = ref.watch(libraryTracksProvider);
    final allTracks = ref.watch(libraryAllTracksProvider).value ?? const <Track>[];
    final tagCounts = ref.watch(libraryTagCountsProvider);

    final offlineCount = allTracks
        .where((t) => t.localPath != null && File(t.localPath!).existsSync())
        .length;
    final artistsCount = allTracks.map((t) => t.artist).toSet().length;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Медиатека'),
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
                        Icon(Icons.check_rounded, size: 16, color: tokens.accent)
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
              onPressed: filterNotifier.clearFilters,
              icon: const Icon(Icons.filter_alt_off_outlined, size: 19),
            ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 6, 14, 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Search across title, artist, album, tags, year, label
                TextField(
                  key: const Key('library-search-field'),
                  onChanged: filterNotifier.setQuery,
                  decoration: InputDecoration(
                    hintText: 'Поиск по трекам, артистам, тегам, году, лейблу…',
                    prefixIcon: const Icon(Icons.search_rounded, size: 19),
                    filled: true,
                    fillColor: tokens.surface,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide(color: tokens.borderSubtle),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide(color: tokens.borderSubtle),
                    ),
                  ),
                ),
                const SizedBox(height: 8),

                // Quick Stats + Source / Offline / Liked filter strip
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      FilterChip(
                        key: const Key('library-filter-offline'),
                        avatar: const Icon(Icons.offline_pin_outlined, size: 15),
                        label: Text('Оффлайн ($offlineCount)'),
                        selected: filter.offlineOnly,
                        onSelected: filterNotifier.setOfflineOnly,
                      ),
                      const SizedBox(width: 6),
                      FilterChip(
                        key: const Key('library-filter-liked'),
                        avatar: const Icon(Icons.favorite_outline_rounded, size: 15),
                        label: const Text('Любимые'),
                        selected: filter.likedOnly,
                        onSelected: filterNotifier.setLikedOnly,
                      ),
                      const SizedBox(width: 8),
                      for (final src in const [
                        (null, 'Все источники'),
                        ('yandex', 'Яндекс'),
                        ('spotify', 'Spotify'),
                        ('youtube', 'YouTube'),
                        ('local', 'Локальные'),
                      ]) ...[
                        ChoiceChip(
                          key: Key('library-src-${src.$1 ?? 'all'}'),
                          label: Text(src.$2),
                          selected: filter.selectedSource == src.$1,
                          onSelected: (_) => filterNotifier.setSource(src.$1),
                        ),
                        const SizedBox(width: 6),
                      ],
                    ],
                  ),
                ),

                // Dynamic collected Tag Cloud
                if (tagCounts.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  SizedBox(
                    height: 32,
                    child: ListView.separated(
                      key: const Key('library-tag-cloud'),
                      scrollDirection: Axis.horizontal,
                      itemCount: tagCounts.length.clamp(0, 24),
                      separatorBuilder: (_, _) => const SizedBox(width: 6),
                      itemBuilder: (context, idx) {
                        final entry = tagCounts[idx];
                        final selected = filter.selectedTag == entry.key;
                        return ChoiceChip(
                          key: Key('library-tag-${entry.key}'),
                          visualDensity: VisualDensity.compact,
                          label: Text('#${entry.key} (${entry.value})'),
                          selected: selected,
                          onSelected: (_) => filterNotifier.setTag(
                            selected ? null : entry.key,
                          ),
                        );
                      },
                    ),
                  ),
                ],

                const SizedBox(height: 8),

                // BPM Filter card + mood presets
                Card(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                    child: Column(
                      children: [
                        Row(
                          children: [
                            Icon(
                              Icons.speed_rounded,
                              size: 18,
                              color: tokens.accent,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                filter.bpmFilterEnabled
                                    ? 'Фильтр BPM: ${filter.minBpm.round()}–${filter.maxBpm.round()}'
                                    : 'Фильтр по BPM • Треков: ${allTracks.length} • Артистов: $artistsCount',
                                key: const Key('library-bpm-label'),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.titleMedium
                                    ?.copyWith(fontSize: 13),
                              ),
                            ),
                            Switch(
                              key: const Key('library-bpm-switch'),
                              value: filter.bpmFilterEnabled,
                              onChanged: filterNotifier.toggleBpmFilter,
                            ),
                          ],
                        ),
                        SmoothExpand(
                          visible: filter.bpmFilterEnabled,
                          child: filter.bpmFilterEnabled
                              ? Column(
                                  children: [
                                    RangeSlider(
                                      key: const Key('library-bpm-slider'),
                                      min: 60,
                                      max: 200,
                                      divisions: 28,
                                      values: RangeValues(
                                        filter.minBpm,
                                        filter.maxBpm,
                                      ),
                                      labels: RangeLabels(
                                        '${filter.minBpm.round()}',
                                        '${filter.maxBpm.round()}',
                                      ),
                                      onChanged: (values) {
                                        filterNotifier.setBpmRange(
                                          values.start,
                                          values.end,
                                        );
                                      },
                                    ),
                                    Wrap(
                                      spacing: 6,
                                      children: [
                                        ActionChip(
                                          visualDensity: VisualDensity.compact,
                                          label: const Text('Чилл 60–95'),
                                          onPressed: () => filterNotifier
                                              .applyBpmMood(60, 95),
                                        ),
                                        ActionChip(
                                          visualDensity: VisualDensity.compact,
                                          label: const Text('Ритм 95–130'),
                                          onPressed: () => filterNotifier
                                              .applyBpmMood(95, 130),
                                        ),
                                        ActionChip(
                                          visualDensity: VisualDensity.compact,
                                          label: const Text('Драйв 130–200'),
                                          onPressed: () => filterNotifier
                                              .applyBpmMood(130, 200),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 4),
                                  ],
                                )
                              : const SizedBox.shrink(),
                        ),
                      ],
                    ),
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
                                    onPressed: filterNotifier.clearFilters,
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
                        track.localPath != null &&
                        File(track.localPath!).existsSync();

                    return HoverLiftCard(
                      borderRadius: 11,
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
                            if (track.effectiveTags.isNotEmpty)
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
                                    color: tokens.accent.withValues(alpha: 0.85),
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
                              onPressed: () => _showTrackMetadataSheet(
                                context,
                                ref,
                                track,
                              ),
                              icon: const Icon(
                                Icons.sell_outlined,
                                size: 16,
                              ),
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
  const _LibraryArt({required this.coverUrl, required this.isOffline});

  final String? coverUrl;
  final bool isOffline;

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
        child: Image.network(
          coverUrl!,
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
