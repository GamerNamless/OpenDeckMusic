import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:opendeck_music_source_api/music_source_api.dart';

import '../../core/theme/app_theme.dart';
import '../auth/auth_controller.dart';
import 'wave_controller.dart';

/// Shows a dialog to create a new playlist (either a multi-source local Isar
/// playlist or a cloud playlist directly inside Yandex Music).
Future<Playlist?> showCreatePlaylistDialog(
  BuildContext context,
  WidgetRef ref,
) async {
  final authStatuses = ref.read(authControllerProvider).value ?? const [];
  final yandexConnected = authStatuses.any(
    (s) => s.sourceId == 'yandex' && s.isConnected,
  );

  final result =
      await showDialog<
        ({String name, String? description, bool syncToYandex})?
      >(
        context: context,
        builder: (_) => _CreatePlaylistDialog(yandexConnected: yandexConnected),
      );

  if (result == null) return null;
  return ref
      .read(waveFeedControllerProvider.notifier)
      .createPlaylist(
        name: result.name,
        description: result.description,
        syncToYandex: result.syncToYandex,
      );
}

/// Explicit destructive-action confirmation for local playlists.
Future<bool> confirmDeletePlaylistDialog(
  BuildContext context,
  Playlist playlist,
) async {
  final confirmed = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (dialogCtx) => AlertDialog(
      key: const Key('delete-playlist-dialog'),
      icon: Icon(
        Icons.delete_forever_rounded,
        color: Theme.of(dialogCtx).colorScheme.error,
      ),
      title: Text('Удалить плейлист «${playlist.name}»?'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            playlist.tracks.isNotEmpty
                ? 'Будут удалены название, описание и список из '
                      '${playlist.tracks.length} треков.'
                : 'Будут удалены название, описание и сохранённый список треков.',
          ),
          const SizedBox(height: 10),
          Text(
            'Сами аудиофайлы и треки, скачанные для оффлайн-прослушивания, '
            'останутся в медиатеке. Это действие нельзя отменить.',
            style: Theme.of(dialogCtx).textTheme.bodySmall,
          ),
        ],
      ),
      actions: [
        TextButton(
          key: const Key('delete-playlist-cancel'),
          onPressed: () => Navigator.of(dialogCtx).pop(false),
          child: const Text('Оставить'),
        ),
        FilledButton.icon(
          key: const Key('delete-playlist-confirm'),
          style: FilledButton.styleFrom(
            backgroundColor: Theme.of(dialogCtx).colorScheme.error,
            foregroundColor: Theme.of(dialogCtx).colorScheme.onError,
          ),
          onPressed: () => Navigator.of(dialogCtx).pop(true),
          icon: const Icon(Icons.delete_forever_rounded, size: 18),
          label: const Text('Удалить плейлист'),
        ),
      ],
    ),
  );
  return confirmed == true;
}

class _CreatePlaylistDialog extends StatefulWidget {
  const _CreatePlaylistDialog({required this.yandexConnected});

  final bool yandexConnected;

  @override
  State<_CreatePlaylistDialog> createState() => _CreatePlaylistDialogState();
}

class _CreatePlaylistDialogState extends State<_CreatePlaylistDialog> {
  final TextEditingController _nameCtrl = TextEditingController();
  final TextEditingController _descCtrl = TextEditingController();
  bool _syncToYandex = false;

  @override
  void dispose() {
    _nameCtrl.dispose();
    _descCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Создать плейлист'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              key: const Key('create-playlist-name-field'),
              controller: _nameCtrl,
              autofocus: true,
              decoration: const InputDecoration(
                labelText: 'Название плейлиста',
                hintText: 'Например: Для стримов или Ночной драйв',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('create-playlist-desc-field'),
              controller: _descCtrl,
              decoration: const InputDecoration(
                labelText: 'Описание (необязательно)',
                border: OutlineInputBorder(),
              ),
            ),
            if (widget.yandexConnected) ...[
              const SizedBox(height: 12),
              SwitchListTile(
                key: const Key('create-playlist-yandex-switch'),
                contentPadding: EdgeInsets.zero,
                title: const Text('Создать в Яндекс.Музыке'),
                subtitle: const Text(
                  'Выкл = локальный мультисервисный плейлист (Яндекс + YT + Spotify + локальные)',
                ),
                value: _syncToYandex,
                onChanged: (v) => setState(() => _syncToYandex = v),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(null),
          child: const Text('Отмена'),
        ),
        FilledButton(
          key: const Key('create-playlist-confirm-btn'),
          onPressed: () {
            final name = _nameCtrl.text.trim();
            if (name.isEmpty) return;
            final desc = _descCtrl.text.trim();
            Navigator.of(context).pop((
              name: name,
              description: desc.isEmpty ? null : desc,
              syncToYandex: _syncToYandex,
            ));
          },
          child: const Text('Создать'),
        ),
      ],
    );
  }
}

/// Shows a bottom sheet to add [track] to any existing custom/Yandex playlist,
/// or create a new playlist on the spot and immediately add [track] to it.
Future<void> showAddToPlaylistSheet(
  BuildContext context,
  WidgetRef ref,
  Track track,
) async {
  final tokens = context.tokens;
  final feed = ref.read(waveFeedControllerProvider);
  final writablePlaylists = feed.playlists
      .where(
        (p) =>
            p.source == 'custom' ||
            (p.source == 'yandex' &&
                track.source == 'yandex' &&
                !p.id.contains(':')),
      )
      .toList();

  await showModalBottomSheet<void>(
    context: context,
    backgroundColor: tokens.surface,
    builder: (sheetCtx) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 12, 8),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Добавить в плейлист',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      Text(
                        '${track.artist} — ${track.title}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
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
          ListTile(
            key: const Key('sheet-create-new-playlist'),
            leading: CircleAvatar(
              backgroundColor: tokens.accent.withValues(alpha: 0.18),
              child: Icon(Icons.add_rounded, color: tokens.accent),
            ),
            title: const Text('Создать новый плейлист'),
            subtitle: const Text('И сразу добавить этот трек'),
            onTap: () async {
              Navigator.of(sheetCtx).pop();
              if (!context.mounted) return;
              final created = await showCreatePlaylistDialog(context, ref);
              if (created != null && context.mounted) {
                await ref
                    .read(waveFeedControllerProvider.notifier)
                    .addTrackToPlaylist(created, track);
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('Добавлено в «${created.name}»')),
                  );
                }
              }
            },
          ),
          const Divider(height: 1),
          if (writablePlaylists.isEmpty)
            Padding(
              padding: const EdgeInsets.all(20),
              child: Text(
                'Пока нет доступных плейлистов — создайте первый выше.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            )
          else
            Flexible(
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: writablePlaylists.length,
                itemBuilder: (_, index) {
                  final pl = writablePlaylists[index];
                  return ListTile(
                    leading: Icon(
                      pl.source == 'custom'
                          ? Icons.library_music_rounded
                          : Icons.queue_music_rounded,
                      color: tokens.accent,
                    ),
                    title: Text(
                      pl.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(
                      pl.source == 'custom'
                          ? 'Локальный плейлист'
                          : 'Яндекс.Музыка',
                    ),
                    onTap: () async {
                      Navigator.of(sheetCtx).pop();
                      await ref
                          .read(waveFeedControllerProvider.notifier)
                          .addTrackToPlaylist(pl, track);
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text('Трек добавлен в «${pl.name}»'),
                          ),
                        );
                      }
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
