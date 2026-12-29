import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:opendeck_music_source_api/music_source_api.dart';

import '../../core/di/kernel_provider.dart';
import '../wave/wave_controller.dart';

String _deterministicRadioSourceId(Uri uri) {
  final digest = sha1.convert(utf8.encode(uri.toString())).toString();
  return 'radio_${digest.substring(0, 16)}';
}

/// Parses direct audio stream URLs, `.m3u`/`.m3u8` entries, and `.pls` playlists
/// into playable OpenDeck [Track] objects (tagged with source `radio`).
List<Track> parseStreamPlaylistContent(
  String raw, {
  required String fallbackName,
}) {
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
    final plsFileMatch = RegExp(
      r'^File(\d+)=(.+)$',
      caseSensitive: false,
    ).firstMatch(line);
    if (plsFileMatch != null) {
      final idx = int.tryParse(plsFileMatch.group(1)!);
      if (idx != null) plsFiles[idx] = plsFileMatch.group(2)!.trim();
      continue;
    }
    final plsTitleMatch = RegExp(
      r'^Title(\d+)=(.+)$',
      caseSensitive: false,
    ).firstMatch(line);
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
          sourceId: _deterministicRadioSourceId(uri),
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
          sourceId: _deterministicRadioSourceId(uri),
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

Future<List<Track>> _resolveRadioTracksFromUrl(
  WidgetRef ref, {
  required String rawUrl,
  required String fallbackName,
}) async {
  final uri = Uri.parse(rawUrl);
  final pathLower = uri.path.toLowerCase();
  final looksLikePlaylist =
      pathLower.endsWith('.m3u') ||
      pathLower.endsWith('.m3u8') ||
      pathLower.endsWith('.pls');

  if (looksLikePlaylist) {
    final factory = ref
        .read(kernelProvider)
        .value
        ?.context
        .tryGet<http.Client Function()>('system:http_client_factory');
    final client = factory?.call() ?? http.Client();
    try {
      final resp = await client
          .get(uri, headers: const <String, String>{'Accept': '*/*'})
          .timeout(const Duration(seconds: 8));
      if (resp.statusCode >= 200 && resp.statusCode < 300) {
        final parsed = parseStreamPlaylistContent(
          utf8.decode(resp.bodyBytes, allowMalformed: true),
          fallbackName: fallbackName,
        );
        if (parsed.isNotEmpty) return parsed;
      }
    } catch (_) {
      // Fall back to direct stream URL if playlist fetch fails (e.g. HLS live).
    } finally {
      client.close();
    }
  }

  return <Track>[
    Track(
      sourceId: _deterministicRadioSourceId(uri),
      source: 'radio',
      title: fallbackName,
      artist: 'Онлайн-радио',
      playbackSource: DirectStreamSource(uri),
    ),
  ];
}

class _AddRadioStreamDialog extends StatefulWidget {
  const _AddRadioStreamDialog();

  @override
  State<_AddRadioStreamDialog> createState() => _AddRadioStreamDialogState();
}

class _AddRadioStreamDialogState extends State<_AddRadioStreamDialog> {
  final _nameCtrl = TextEditingController();
  final _urlCtrl = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _nameCtrl.dispose();
    _urlCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Добавить радио / URL-поток'),
      content: SizedBox(
        width: 400,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              key: const Key('radio-name-field'),
              controller: _nameCtrl,
              decoration: const InputDecoration(
                labelText: 'Название станции',
                hintText: 'Например: Lo-Fi Chill Radio',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              key: const Key('radio-url-field'),
              controller: _urlCtrl,
              decoration: const InputDecoration(
                labelText: 'Прямой URL (http/https, M3U, PLS)',
                hintText: 'https://stream.example.com/radio.mp3',
                border: OutlineInputBorder(),
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  _error!,
                  style: TextStyle(
                    fontSize: 12,
                    color: Theme.of(context).colorScheme.error,
                  ),
                ),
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
          key: const Key('radio-add-confirm-btn'),
          onPressed: () {
            final rawUrl = _urlCtrl.text.trim();
            final uri = Uri.tryParse(rawUrl);
            if (uri == null ||
                (!uri.isScheme('http') && !uri.isScheme('https')) ||
                uri.host.trim().isEmpty) {
              setState(
                () => _error = 'Укажите корректную http/https ссылку на поток.',
              );
              return;
            }
            Navigator.of(context).pop((
              name: _nameCtrl.text.trim().isEmpty
                  ? uri.host
                  : _nameCtrl.text.trim(),
              url: rawUrl,
            ));
          },
          child: const Text('Добавить'),
        ),
      ],
    );
  }
}

/// Dialog allowing users to add an internet radio station or direct audio URL
/// (MP3/AAC/OGG/M3U/PLS) straight into a custom OpenDeck playlist.
Future<void> showAddRadioStreamDialog(
  BuildContext context,
  WidgetRef ref,
) async {
  final result = await showDialog<({String name, String url})?>(
    context: context,
    builder: (_) => const _AddRadioStreamDialog(),
  );
  if (result == null) return;

  final tracks = await _resolveRadioTracksFromUrl(
    ref,
    rawUrl: result.url,
    fallbackName: result.name,
  );
  if (!context.mounted) return;

  final feedCtrl = ref.read(waveFeedControllerProvider.notifier);
  var target = ref
      .read(waveFeedControllerProvider)
      .playlists
      .where((p) => p.source == 'custom' && p.name == 'Радио')
      .firstOrNull;
  target ??= await feedCtrl.createPlaylist(
    name: 'Радио',
    description: 'Интернет-радио и потоки по URL',
  );
  if (target != null) {
    for (final track in tracks) {
      await feedCtrl.addTrackToPlaylist(target, track);
    }
  }
  if (context.mounted) {
    final label = tracks.length > 1
        ? 'Добавлено станций: ${tracks.length} в плейлист «Радио»'
        : 'Станция «${result.name}» добавлена в плейлист «Радио»';
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(label)));
  }
}
