import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';
import '../../shared/widgets/smooth_animations.dart';
import '../player/player_controller.dart';
import 'library_controller.dart';

class LibraryScreen extends ConsumerWidget {
  const LibraryScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = context.tokens;
    final filter = ref.watch(libraryFilterProvider);
    final filterNotifier = ref.read(libraryFilterProvider.notifier);
    final tracksAsync = ref.watch(libraryTracksProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('Медиатека')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 6, 14, 6),
            child: Column(
              children: [
                TextField(
                  key: const Key('library-search-field'),
                  onChanged: filterNotifier.setQuery,
                  decoration: InputDecoration(
                    hintText: 'Поиск по трекам, артистам, альбомам…',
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
                                    : 'Фильтр по BPM',
                                key: const Key('library-bpm-label'),
                                style: Theme.of(context).textTheme.titleMedium
                                    ?.copyWith(fontSize: 13.5),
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
                              ? RangeSlider(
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
                      padding: const EdgeInsets.all(24),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 420),
                        child: Card(
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.library_music_rounded,
                                  size: 44,
                                  color: tokens.accent,
                                ),
                                const SizedBox(height: 14),
                                Text(
                                  filter.bpmFilterEnabled ||
                                          filter.query.trim().isNotEmpty
                                      ? 'По заданному фильтру треки не найдены'
                                      : 'Локальная медиатека и фильтр BPM',
                                  textAlign: TextAlign.center,
                                  style: Theme.of(context)
                                      .textTheme
                                      .titleMedium,
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  'Скачивайте треки в оффлайн-кэш из плеера — '
                                  'Rust DSP автоматически определит их BPM и сохранит в Isar.',
                                  textAlign: TextAlign.center,
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  );
                }

                return ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                  itemCount: tracks.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (context, index) {
                    final track = tracks[index];
                    final isOfflineReady =
                        track.localPath != null &&
                        File(track.localPath!).existsSync();

                    return Card(
                      child: ListTile(
                        key: Key('library-track-${track.sourceId}'),
                        leading: CircleAvatar(
                          backgroundColor: tokens.surfaceElevated,
                          child: Icon(
                            isOfflineReady
                                ? Icons.offline_pin_rounded
                                : Icons.music_note_rounded,
                            color: isOfflineReady
                                ? tokens.accentSecondary
                                : tokens.accent,
                          ),
                        ),
                        title: Text(
                          track.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          '${track.artist} • ${track.source}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        trailing: track.bpm != null
                            ? Chip(
                                visualDensity: VisualDensity.compact,
                                label: Text('${track.bpm!.round()} BPM'),
                              )
                            : null,
                        onTap: () {
                          ref
                              .read(playerControllerProvider.notifier)
                              .setQueueAndPlay(tracks, startIndex: index);
                        },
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
}
