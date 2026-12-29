import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:opendeck_music_source_api/music_source_api.dart';

import '../../../core/lyrics/lyrics_plugin.dart';
import '../../../core/theme/app_theme.dart';

/// Synced `.lrc` lyrics view displayed inside FullPlayerScreen with
/// auto-scroll, active-line highlighting, and tap-to-seek.
class LyricsPanel extends ConsumerStatefulWidget {
  const LyricsPanel({
    super.key,
    required this.track,
    required this.position,
    required this.onSeek,
  });

  final Track track;
  final Duration position;
  final ValueChanged<Duration> onSeek;

  @override
  ConsumerState<LyricsPanel> createState() => _LyricsPanelState();
}

class _LyricsPanelState extends ConsumerState<LyricsPanel> {
  final ScrollController _scrollCtrl = ScrollController();
  int _lastActive = -1;

  @override
  void didUpdateWidget(covariant LyricsPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.track.key != widget.track.key) {
      _lastActive = -1;
      if (_scrollCtrl.hasClients) {
        _scrollCtrl.jumpTo(0.0);
      }
    }
  }

  @override
  void dispose() {
    _scrollCtrl.dispose();
    super.dispose();
  }

  void _scrollToActive(int idx) {
    if (idx < 0 || idx == _lastActive || !_scrollCtrl.hasClients) return;
    _lastActive = idx;
    final target = (idx * 38.0 - 96.0).clamp(
      0.0,
      _scrollCtrl.position.maxScrollExtent,
    );
    _scrollCtrl.animateTo(
      target,
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final lyricsAsync = ref.watch(trackLyricsProvider(widget.track));

    return Container(
      key: const Key('full-player-lyrics-panel'),
      height: 290,
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: tokens.surfaceElevated.withValues(alpha: 0.72),
        borderRadius: BorderRadius.circular(tokens.cardRadius + 6),
        border: Border.all(
          color: tokens.borderSubtle.withValues(alpha: tokens.borderOpacity),
        ),
      ),
      child: lyricsAsync.when(
        loading: () => const Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircularProgressIndicator(strokeWidth: 2.2),
              SizedBox(height: 10),
              Text('Ищу текст песни…'),
            ],
          ),
        ),
        error: (_, _) => Center(
          child: Text(
            'Не удалось загрузить текст',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
        data: (result) {
          if (result == null || result.isEmpty) {
            return Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.lyrics_outlined,
                    size: 32,
                    color: tokens.textSecondary,
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'Текст не найден',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Положите .lrc файл рядом с треком или проверьте интернет.',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            );
          }

          final activeIdx = result.activeIndexAt(widget.position);
          if (result.isSynced && activeIdx >= 0) {
            WidgetsBinding.instance.addPostFrameCallback(
              (_) => _scrollToActive(activeIdx),
            );
          }

          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(Icons.lyrics_rounded, size: 15, color: tokens.accent),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      result.sourceLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: tokens.accentSecondary,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  if (result.isSynced)
                    Expanded(
                      child: Text(
                        'Нажмите на строку для перемотки',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.end,
                        style: Theme.of(context).textTheme.bodySmall
                            ?.copyWith(fontSize: 10.5),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Expanded(
                child: ListView.builder(
                  controller: _scrollCtrl,
                  itemCount: result.lines.length,
                  itemBuilder: (context, i) {
                    final line = result.lines[i];
                    final active = result.isSynced && i == activeIdx;
                    return InkWell(
                      borderRadius: BorderRadius.circular(8),
                      onTap: result.isSynced
                          ? () => widget.onSeek(line.timestamp)
                          : null,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 7,
                        ),
                        child: Text(
                          line.text,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: active ? 16 : 13.5,
                            fontWeight: active
                                ? FontWeight.w800
                                : FontWeight.w500,
                            color: active
                                ? tokens.textPrimary
                                : tokens.textSecondary,
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
