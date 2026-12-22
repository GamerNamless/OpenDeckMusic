import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';
import '../../shared/widgets/smooth_animations.dart';
import '../player/player_controller.dart';

class QueueScreen extends ConsumerWidget {
  const QueueScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = context.tokens;
    final state = ref.watch(playerControllerProvider);
    final controller = ref.read(playerControllerProvider.notifier);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Очередь'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: TextButton.icon(
              key: const Key('queue-load-mix'),
              onPressed: state.isLoadingQueue
                  ? null
                  : () => controller.loadInfiniteMix(autoPlay: true),
              icon: const Icon(Icons.shuffle_rounded),
              label: const Text('Микс'),
            ),
          ),
        ],
      ),
      body: state.isLoadingQueue
          ? const Center(child: CircularProgressIndicator())
          : state.queue.isEmpty
          ? Center(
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
                            Icons.queue_music_rounded,
                            size: 44,
                            color: tokens.accent,
                          ),
                          const SizedBox(height: 14),
                          Text(
                            'Бесконечная очередь (Round-Robin)',
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          const SizedBox(height: 8),
                          Text(
                            state.errorMessage ??
                                'Нажмите «Микс», чтобы загрузить поток треков из всех подключённых источников без рекламы.',
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            )
          : ListView.separated(
              padding: const EdgeInsets.all(14),
              itemCount: state.queue.length,
              separatorBuilder: (_, _) => const SizedBox(height: 6),
              itemBuilder: (context, index) {
                final track = state.queue[index];
                final isCurrent = index == state.currentIndex;

                return HoverLiftCard(
                  selected: isCurrent,
                  borderRadius: 11,
                  hoverScale: 1.004,
                  onTap: () => controller.playAt(index),
                  child: ListTile(
                    key: Key('queue-item-$index'),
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
                      child: Icon(
                        isCurrent && state.isPlaying
                            ? Icons.equalizer_rounded
                            : Icons.music_note_rounded,
                        size: 18,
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
                    trailing: _SourcePill(source: track.source),
                  ),
                );
              },
            ),
    );
  }
}

class _SourcePill extends StatelessWidget {
  const _SourcePill({required this.source});

  final String source;

  @override
  Widget build(BuildContext context) {
    final color = switch (source) {
      'yandex' => const Color(0xFFFFD646),
      'youtube' => const Color(0xFFFF4E45),
      'spotify' => const Color(0xFF1ED760),
      'local' => const Color(0xFF64B5F6),
      _ => context.tokens.textSecondary,
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Text(
        source,
        style: TextStyle(
          color: color,
          fontSize: 11,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}
