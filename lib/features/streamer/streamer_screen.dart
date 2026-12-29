import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:opendeck_music_source_api/music_source_api.dart';
import 'package:opendeck_plugin_integration_streamer_overlay/integration_streamer_overlay.dart';

import '../../core/di/kernel_provider.dart';
import '../../core/theme/app_theme.dart';
import '../../shared/widgets/opendeck_logo.dart';
import '../../shared/widgets/smooth_animations.dart';
import '../player/player_controller.dart';

/// Dedicated "Стример" studio controlling the standalone
/// `integration:streamer_overlay` plugin with live interactive OBS alert preview.
class StreamerScreen extends ConsumerStatefulWidget {
  const StreamerScreen({super.key});

  @override
  ConsumerState<StreamerScreen> createState() => _StreamerScreenState();
}

class _StreamerScreenState extends ConsumerState<StreamerScreen> {
  StreamSubscription<StreamerOverlayState>? _sub;
  StreamerOverlayService? _boundService;
  StreamerOverlayState? _overlayState;
  String? _statusMessage;
  bool _serverToggleBusy = false;

  void _bind(StreamerOverlayService? service) {
    if (identical(service, _boundService)) return;
    _sub?.cancel();
    _boundService = service;
    _overlayState = service?.currentState;
    if (service != null) {
      _sub = service.onStateChanged.listen((next) {
        if (mounted) setState(() => _overlayState = next);
      });
    }
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  Future<void> _copyText(String text, String label) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (mounted) {
      setState(() => _statusMessage = '$label скопирован: $text');
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final kernelAsync = ref.watch(kernelProvider);
    final playerSnap = ref.watch(
      playerControllerProvider.select(
        (s) => (
          currentTrack: s.currentTrack,
          isPlaying: s.isPlaying,
          duration: s.duration,
        ),
      ),
    );
    final service = kernelAsync.value?.context.tryGet<StreamerOverlayService>(
      StreamerOverlayService.serviceName,
    );
    _bind(service);

    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        title: const Text('Стример • OBS Алерт'),
        actions: [
          if (service != null)
            Padding(
              padding: const EdgeInsets.only(right: 10),
              child: FilledButton.tonalIcon(
                key: const Key('streamer-test-alert-btn'),
                onPressed: () {
                  service.triggerTestAlert();
                  setState(() => _statusMessage = 'Тестовый алерт отправлен в OBS и превью!');
                },
                icon: const Icon(Icons.bolt_rounded, size: 17),
                label: const Text('Тест алерта'),
              ),
            ),
        ],
      ),
      body: service == null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 420),
                  child: Card(
                    child: Padding(
                      padding: const EdgeInsets.all(22),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.live_tv_rounded,
                            size: 42,
                            color: tokens.accent,
                          ),
                          const SizedBox(height: 12),
                          Text(
                            'Плагин стримера отключён',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'Включите встроенный плагин integration:streamer_overlay, '
                            'чтобы запускать локальный OBS Browser Source алерт с обложкой, '
                            'автором, иконкой сервиса и названием трека.',
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                          const SizedBox(height: 14),
                          FilledButton.icon(
                            key: const Key('streamer-enable-plugin-btn'),
                            onPressed: () => ref
                                .read(kernelProvider.notifier)
                                .setPluginEnabled(
                                  StreamerOverlayPlugin.pluginId,
                                  enabled: true,
                                ),
                            icon: const Icon(Icons.power_settings_new_rounded),
                            label: const Text('Включить плагин'),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            )
          : _buildStudio(
              context,
              service,
              _overlayState ?? service.currentState,
              currentTrack: playerSnap.currentTrack,
              isPlaying: playerSnap.isPlaying,
              duration: playerSnap.duration,
            ),
    );
  }

  Widget _buildStudio(
    BuildContext context,
    StreamerOverlayService service,
    StreamerOverlayState state, {
    required Track? currentTrack,
    required bool isPlaying,
    required Duration duration,
  }) {
    final tokens = context.tokens;
    final cfg = state.config;
    final previewTrack = state.nowPlaying ??
        (currentTrack != null
            ? StreamerNowPlaying(
                title: currentTrack.title,
                artist: currentTrack.artist,
                album: currentTrack.album,
                coverUrl: currentTrack.coverUrl,
                source: currentTrack.source,
                sourceLabel: currentTrack.source,
                isPlaying: isPlaying,
                positionMs: 0,
                durationMs: duration.inMilliseconds,
                bpm: currentTrack.bpm,
                year: currentTrack.year,
                tags: currentTrack.effectiveTags,
                alertTriggerId: 0,
              )
            : const StreamerNowPlaying(
                title: 'Midnight Neon Drive',
                artist: 'OpenDeck Synthwave',
                album: 'Stream Live Preview',
                source: 'yandex',
                sourceLabel: 'Яндекс.Музыка',
                isPlaying: true,
                positionMs: 64000,
                durationMs: 204000,
                bpm: 124,
                year: 2026,
                tags: ['synthwave', 'драйв', '2020е'],
                alertTriggerId: 0,
              ));

    return SingleChildScrollView(
      key: const Key('streamer-studio-scroll'),
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 1. Live Interactive Stream Alert Preview
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.preview_rounded, color: tokens.accent, size: 19),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Живой предпросмотр OBS-алерта',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                      ),
                      Chip(
                        visualDensity: VisualDensity.compact,
                        label: Text(cfg.theme.label),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(20),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(14),
                      gradient: const LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [Color(0xFF0A0D16), Color(0xFF151929)],
                      ),
                      border: Border.all(color: tokens.borderSubtle),
                    ),
                    child: Align(
                      alignment: switch (cfg.position) {
                        StreamerAlertPosition.bottomLeft => Alignment.bottomLeft,
                        StreamerAlertPosition.bottomRight => Alignment.bottomRight,
                        StreamerAlertPosition.topLeft => Alignment.topLeft,
                        StreamerAlertPosition.topRight => Alignment.topRight,
                      },
                      child: SmoothEntrance(
                        key: ValueKey<String>(
                          '${previewTrack.alertTriggerId}-${cfg.theme.id}-${cfg.accentHex}',
                        ),
                        child: _LiveStreamerAlertPreview(
                          track: previewTrack,
                          config: cfg,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),

          const SizedBox(height: 12),

          // 2. Local OBS Browser Source Server Controls
          Card(
            key: const Key('streamer-server-card'),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 9,
                        height: 9,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: state.isRunning
                              ? tokens.accentSecondary
                              : tokens.textSecondary,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          state.isRunning
                              ? 'OBS-сервер активен (порт ${state.boundPort ?? cfg.port} • клиентов: ${state.connectedClients})'
                              : 'OBS-сервер остановлен',
                          key: const Key('streamer-server-status'),
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                      ),
                      Switch(
                        key: const Key('streamer-server-switch'),
                        value: state.isRunning,
                        onChanged: _serverToggleBusy
                            ? null
                            : (enabled) async {
                                setState(() => _serverToggleBusy = true);
                                try {
                                  if (enabled) {
                                    await service.startServer();
                                  } else {
                                    await service.stopServer();
                                  }
                                } finally {
                                  if (mounted) {
                                    setState(() => _serverToggleBusy = false);
                                  }
                                }
                              },
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'В OBS Studio добавьте источник «Браузер» (Browser Source) → вставьте URL ниже (ширина 520, высота 160). Фон прозрачный автоматически.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FilledButton.tonalIcon(
                        key: const Key('streamer-copy-url-btn'),
                        onPressed: () =>
                            _copyText(state.overlayUrl, 'OBS URL'),
                        icon: const Icon(Icons.copy_rounded, size: 16),
                        label: Text('Копировать: ${state.overlayUrl}'),
                      ),
                      OutlinedButton.icon(
                        onPressed: () => _copyText(state.apiUrl, 'JSON API'),
                        icon: const Icon(Icons.data_object_rounded, size: 16),
                        label: const Text('JSON API для ботов'),
                      ),
                    ],
                  ),
                  if (state.lastError != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      state.lastError!,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ],
                  if (_statusMessage != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      _statusMessage!,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: tokens.accentSecondary,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),

          const SizedBox(height: 12),

          // 3. Alert Style, Position, Timing & Visibility
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Настройка внешнего вида алерта',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 10),
                  Text('Стиль карточки', style: Theme.of(context).textTheme.bodySmall),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final theme in StreamerAlertTheme.values)
                        ChoiceChip(
                          key: Key('streamer-theme-${theme.id}'),
                          label: Text(theme.label),
                          selected: cfg.theme == theme,
                          onSelected: (_) =>
                              service.updateConfig(cfg.copyWith(theme: theme)),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Text('Позиция в кадре OBS', style: Theme.of(context).textTheme.bodySmall),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final pos in StreamerAlertPosition.values)
                        ChoiceChip(
                          label: Text(pos.label),
                          selected: cfg.position == pos,
                          onSelected: (_) =>
                              service.updateConfig(cfg.copyWith(position: pos)),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Text('Акцентный цвет алерта', style: Theme.of(context).textTheme.bodySmall),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final hex in const [
                        '#8B5CF6',
                        '#FFD646',
                        '#1ED760',
                        '#06B6D4',
                        '#F472B6',
                        '#FF5A6E',
                      ])
                        InkWell(
                          onTap: () =>
                              service.updateConfig(cfg.copyWith(accentHex: hex)),
                          borderRadius: BorderRadius.circular(999),
                          child: Container(
                            width: 26,
                            height: 26,
                            decoration: BoxDecoration(
                              color: tryParseHexColor(hex) ?? tokens.accent,
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: cfg.accentHex == hex
                                    ? Colors.white
                                    : Colors.transparent,
                                width: 2.2,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          cfg.autoHideSeconds == 0
                              ? 'Режим показа: Всегда на экране'
                              : 'Автоскрытие алерта через ${cfg.autoHideSeconds} сек после смены трека',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ),
                    ],
                  ),
                  Slider(
                    value: cfg.autoHideSeconds.toDouble().clamp(0, 20),
                    min: 0,
                    max: 20,
                    divisions: 20,
                    label: cfg.autoHideSeconds == 0
                        ? 'Всегда'
                        : '${cfg.autoHideSeconds}с',
                    onChanged: (v) => service.updateConfig(
                      cfg.copyWith(autoHideSeconds: v.round()),
                    ),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Показывать обложку трека'),
                    value: cfg.showCover,
                    onChanged: (v) =>
                        service.updateConfig(cfg.copyWith(showCover: v)),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Показывать иконку и бейдж сервиса'),
                    value: cfg.showSourceIcon,
                    onChanged: (v) =>
                        service.updateConfig(cfg.copyWith(showSourceIcon: v)),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Показывать BPM, год и теги'),
                    value: cfg.showTags,
                    onChanged: (v) =>
                        service.updateConfig(cfg.copyWith(showTags: v)),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Показывать полосу прогресса'),
                    value: cfg.showProgress,
                    onChanged: (v) =>
                        service.updateConfig(cfg.copyWith(showProgress: v)),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _LiveStreamerAlertPreview extends StatelessWidget {
  const _LiveStreamerAlertPreview({
    required this.track,
    required this.config,
  });

  final StreamerNowPlaying track;
  final StreamerAlertConfig config;

  @override
  Widget build(BuildContext context) {
    final accent = tryParseHexColor(config.accentHex) ?? const Color(0xFF8B5CF6);
    final srcColor = switch (track.source) {
      'yandex' => const Color(0xFFFFD646),
      'spotify' => const Color(0xFF1ED760),
      'youtube' => const Color(0xFFFF4E45),
      'local' => const Color(0xFF38BDF8),
      _ => accent,
    };
    final radius = switch (config.theme) {
      StreamerAlertTheme.minimalPill => 999.0,
      StreamerAlertTheme.cyberCard => 10.0,
      StreamerAlertTheme.broadcastBar => 12.0,
      StreamerAlertTheme.glassNeon => 18.0,
    };
    final progress = track.durationMs > 0
        ? (track.positionMs / track.durationMs).clamp(0.0, 1.0)
        : 0.35;

    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 420),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 220),
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: const Color(0xEB111420),
          borderRadius: BorderRadius.circular(radius),
          border: config.theme == StreamerAlertTheme.broadcastBar
              ? Border(
                  left: BorderSide(color: accent, width: 4),
                  top: BorderSide(color: Colors.white.withValues(alpha: 0.1)),
                  right: BorderSide(color: Colors.white.withValues(alpha: 0.1)),
                  bottom: BorderSide(color: Colors.white.withValues(alpha: 0.1)),
                )
              : Border.all(
                  color: config.theme == StreamerAlertTheme.cyberCard
                      ? accent
                      : Colors.white.withValues(alpha: 0.15),
                  width: config.theme == StreamerAlertTheme.cyberCard ? 1.5 : 1,
                ),
          boxShadow: [
            BoxShadow(
              color: accent.withValues(alpha: 0.24),
              blurRadius: 22,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 16, 10),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (config.showCover) ...[
                    ClipRRect(
                      borderRadius: BorderRadius.circular(
                        config.theme == StreamerAlertTheme.minimalPill ? 999 : 11,
                      ),
                      child: SizedBox(
                        width: 54,
                        height: 54,
                        child: track.coverUrl != null &&
                                track.coverUrl!.isNotEmpty
                            ? Image.network(
                                track.coverUrl!,
                                fit: BoxFit.cover,
                                errorBuilder: (_, _, _) =>
                                    const Center(child: OpenDeckLogo(size: 46)),
                              )
                            : const Center(child: OpenDeckLogo(size: 48)),
                      ),
                    ),
                    const SizedBox(width: 12),
                  ],
                  Flexible(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Wrap(
                          spacing: 6,
                          runSpacing: 2,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            if (config.showSourceIcon)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: srcColor.withValues(alpha: 0.18),
                                  borderRadius: BorderRadius.circular(999),
                                  border: Border.all(
                                    color: srcColor.withValues(alpha: 0.5),
                                  ),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.music_note_rounded,
                                      size: 10,
                                      color: srcColor,
                                    ),
                                    const SizedBox(width: 3),
                                    Text(
                                      track.sourceLabel.toUpperCase(),
                                      style: TextStyle(
                                        fontSize: 9,
                                        fontWeight: FontWeight.w700,
                                        color: srcColor,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            Text(
                              track.isPlaying ? 'СЕЙЧАС ИГРАЕТ' : 'НА ПАУЗЕ',
                              style: const TextStyle(
                                fontSize: 9.5,
                                fontWeight: FontWeight.w600,
                                color: Color(0xFF94A3B8),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 3),
                        Text(
                          track.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
                          ),
                        ),
                        Text(
                          track.album != null && track.album!.isNotEmpty
                              ? '${track.artist} • ${track.album}'
                              : track.artist,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12,
                            color: Color(0xFFCBD5E1),
                          ),
                        ),
                        if (config.showTags &&
                            (track.bpm != null || track.tags.isNotEmpty)) ...[
                          const SizedBox(height: 4),
                          Wrap(
                            spacing: 4,
                            children: [
                              if (track.bpm != null)
                                _MiniTag('${track.bpm!.round()} BPM'),
                              if (track.year != null)
                                _MiniTag('${track.year}'),
                              for (final tag in track.tags.take(2))
                                _MiniTag('#$tag'),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
            if (config.showProgress &&
                config.theme != StreamerAlertTheme.minimalPill)
              LinearProgressIndicator(
                value: progress,
                minHeight: 3,
                backgroundColor: Colors.white.withValues(alpha: 0.08),
                valueColor: AlwaysStoppedAnimation<Color>(accent),
              ),
          ],
        ),
      ),
    );
  }
}

class _MiniTag extends StatelessWidget {
  const _MiniTag(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(5),
      ),
      child: Text(
        label,
        style: const TextStyle(fontSize: 9.5, color: Color(0xFF94A3B8)),
      ),
    );
  }
}
