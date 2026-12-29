import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:opendeck_music_source_api/music_source_api.dart';

import '../wave/wave_controller.dart';

/// Parses direct audio stream URLs, `.m3u`/`.m3u8` entries, and `.pls` playlists
/// into playable OpenDeck [Track] objects (tagged with source `radio`).
List<Track> parseStreamPlaylistContent(String raw, {required String fallbackName}) {
  final lines = const LineSplitter()
      .convert(raw)
      .map((l) => l.trim())
      .where((l) => l.isNotEmpty)
      .toList();
  final tracks = <Track>[];
  String? pendingTitle;

    final plsFiles = <int, String>{};
    final plsTitles = <int, String>{};
    for (final line in lines) {
      if (line.startsWith('#EXTINF:')) {
        final comma = line.indexOf(',');
        if (comma >= 0 && comma + 1 < line.length) {
          pendingTitle = line.substring(comma + 1).trim();
        }
        continue;
      }
      final plsFileMatch = RegExp(r'^File(\d+)=(.+)$', caseSensitive: false).firstMatch(line);
      if (plsFileMatch != null) {
        final idx = int.tryParse(plsFileMatch.group(1)!);
        if (idx != null) plsFiles[idx] = plsFileMatch.group(2)!.trim();
        continue;
      }
      final plsTitleMatch = RegExp(r'^Title(\d+)=(.+)$', caseSensitive: false).firstMatch(line);
      if (plsTitleMatch != null) {
        final idx = int.tryParse(plsTitleMatch.group(1)!);
        if (idx != null) plsTitles[idx] = plsTitleMatch.group(2)!.trim();
        continue;
      }
      if (line.startsWith('#') || line.startsWith('[')) continue;
      final uri = Uri.tryParse(line);
      if (uri != null && (uri.isScheme('http') || uri.isScheme('https'))) {
        tracks.add(
          Track(
            sourceId: 'radio_${uri.toString().hashCode.abs()}',
            source: 'radio',
            title: pendingTitle ?? fallbackName,
            artist: 'Онлайн-радио',
            playbackSource: DirectStreamSource(uri),
          ),
        );
        pendingTitle = null;
      }
    }
    final sortedPlsKeys = plsFiles.keys.toList()..sort();
    for (final idx in sortedPlsKeys) {
      final uri = Uri.tryParse(plsFiles[idx]!);
      if (uri != null && (uri.isScheme('http') || uri.isScheme('https'))) {
        tracks.add(
          Track(
            sourceId: 'radio_${uri.toString().hashCode.abs()}',
            source: 'radio',
            title: plsTitles[idx] ?? fallbackName,
            artist: 'Онлайн-радио',
            playbackSource: DirectStreamSource(uri),
          ),
        );
      }
    }
  return tracks;
}

/// Dialog allowing users to add an internet radio station or direct audio URL
/// (MP3/AAC/OGG/M3U/PLS) straight into a custom OpenDeck playlist.
Future<void> showAddRadioStreamDialog(
  BuildContext context,
  WidgetRef ref,
) async {
  final nameCtrl = TextEditingController();
  final urlCtrl = TextEditingController();
  String? error;

  final result = await showDialog<({String name, String url})?>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (_, setDialogState) => AlertDialog(
        title: const Text('Добавить радио / URL-поток'),
        content: SizedBox(
          width: 400,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                key: const Key('radio-name-field'),
                controller: nameCtrl,
                decoration: const InputDecoration(
                  labelText: 'Название станции',
                  hintText: 'Например: Lo-Fi Chill Radio',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                key: const Key('radio-url-field'),
                controller: urlCtrl,
                decoration: const InputDecoration(
                  labelText: 'Прямой URL (http/https, M3U, PLS)',
                  hintText: 'https://stream.example.com/radio.mp3',
                  border: OutlineInputBorder(),
                ),
              ),
              if (error != null) ...[
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    error!,
                    style: TextStyle(
                      fontSize: 12,
                      color: Theme.of(ctx).colorScheme.error,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(null),
            child: const Text('Отмена'),
          ),
          FilledButton(
            key: const Key('radio-add-confirm-btn'),
            onPressed: () {
              final rawUrl = urlCtrl.text.trim();
              final uri = Uri.tryParse(rawUrl);
              if (uri == null ||
                  (!uri.isScheme('http') && !uri.isScheme('https'))) {
                setDialogState(
                  () => error = 'Укажите корректную http/https ссылку на поток.',
                );
                return;
              }
              Navigator.of(ctx).pop((
                name: nameCtrl.text.trim().isEmpty
                    ? uri.host
                    : nameCtrl.text.trim(),
                url: rawUrl,
              ));
            },
            child: const Text('Добавить'),
          ),
        ],
      ),
    ),
  );
  nameCtrl.dispose();
  urlCtrl.dispose();
  if (result == null) return;

  final track = Track(
    sourceId: 'radio_${result.url.hashCode.abs()}',
    source: 'radio',
    title: result.name,
    artist: 'Онлайн-радио',
    playbackSource: DirectStreamSource(Uri.parse(result.url)),
  );
  final feedCtrl = ref.read(waveFeedControllerProvider.notifier);
  final existing = ref
      .read(waveFeedControllerProvider)
      .playlists
      .where((p) => p.source == 'custom' && p.name == 'Радио')
      .firstOrNull;
  if (existing != null) {
    await feedCtrl.addTrackToPlaylist(existing, track);
  } else {
    final created = await feedCtrl.createPlaylist(
      name: 'Радио',
      description: 'Интернет-радио и потоки по URL',
    );
    if (created != null) {
      await feedCtrl.addTrackToPlaylist(created, track);
    }
  }
  if (context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Станция «${result.name}» добавлена в плейлист «Радио»')),
    );
  }
}
