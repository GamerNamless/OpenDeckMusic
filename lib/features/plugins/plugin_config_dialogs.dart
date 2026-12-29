import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/di/kernel_provider.dart';
import '../../core/router/app_router.dart';
import '../../core/system/backup_scheduler_plugin.dart';
import '../../core/system/cache_manager_plugin.dart';
import '../../core/system/discord_rpc_plugin.dart';
import '../../core/system/global_hotkeys_plugin.dart';
import '../../core/system/network_proxy_plugin.dart';
import '../../core/update/system_update_plugin.dart';
import '../player/widgets/equalizer_sheet.dart';

/// Shared configuration dialogs for configurable built-in plugins, reusable
/// from both `PluginsScreen` and `SettingsScreen`.
Future<void> openPluginConfigDialog(
  BuildContext context,
  WidgetRef ref,
  ManagedPluginInfo plugin,
) async {
  if (plugin.id == 'dsp:visualizer') {
    final currentBands = (plugin.config['bandCount'] as int?) ?? 32;
    var selectedBands = currentBands <= 20
        ? 16
        : currentBands >= 40
        ? 48
        : 32;
    final saved = await showDialog<int?>(
      context: context,
      builder: (dialogCtx) => StatefulBuilder(
        builder: (_, setDialogState) => AlertDialog(
          title: const Text('Настройки FFT-эквалайзера'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Количество полос FFT-спектра:'),
              const SizedBox(height: 12),
              SegmentedButton<int>(
                segments: const [
                  ButtonSegment(value: 16, label: Text('16')),
                  ButtonSegment(value: 32, label: Text('32')),
                  ButtonSegment(value: 48, label: Text('48')),
                ],
                selected: {selectedBands},
                onSelectionChanged: (sel) =>
                    setDialogState(() => selectedBands = sel.first),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogCtx).pop(null),
              child: const Text('Отмена'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogCtx).pop(selectedBands),
              child: const Text('Применить'),
            ),
          ],
        ),
      ),
    );
    if (saved != null && context.mounted) {
      await ref
          .read(kernelProvider.notifier)
          .updatePluginConfig(plugin.id, {'bandCount': saved});
    }
    return;
  }

  if (plugin.id == 'music_source:local_files') {
    final currentDirs = (plugin.config['directories'] as List?)
            ?.whereType<String>()
            .join('\n') ??
        '';
    final saved = await showDialog<String?>(
      context: context,
      builder: (_) => _SingleFieldConfigDialog(
        title: 'Папки локальной музыки',
        label: 'Пути к папкам (по одному на строку)',
        hint: r'C:\Users\root\Music',
        initialValue: currentDirs,
        maxLines: 4,
      ),
    );
    if (saved != null && context.mounted) {
      final dirs = saved
          .split('\n')
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList();
      await ref
          .read(kernelProvider.notifier)
          .updatePluginConfig(plugin.id, {'directories': dirs});
    }
    return;
  }

  if (plugin.id == 'music_source:spotify') {
    final saved = await showDialog<String?>(
      context: context,
      builder: (_) => _SingleFieldConfigDialog(
        title: 'Настройки Spotify PKCE',
        label: 'Spotify Client ID (без client_secret)',
        initialValue: (plugin.config['clientId'] as String?) ?? '',
      ),
    );
    if (saved != null && context.mounted) {
      await ref
          .read(kernelProvider.notifier)
          .updatePluginConfig(plugin.id, {'clientId': saved.trim()});
    }
    return;
  }

  if (plugin.id == 'music_source:yandex' ||
      plugin.id == 'music_source:youtube_music') {
    final currentFilter = (plugin.config['filterAds'] as bool?) ?? true;
    var enabled = currentFilter;
    final saved = await showDialog<bool?>(
      context: context,
      builder: (dialogCtx) => StatefulBuilder(
        builder: (_, setDialogState) => AlertDialog(
          title: Text('Настройки ${plugin.id}'),
          content: SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Фильтр рекламы в рекомендациях'),
            subtitle: const Text(
              'Отбрасывает промо-элементы, баннеры и вставки до попадания в очередь',
            ),
            value: enabled,
            onChanged: (v) => setDialogState(() => enabled = v),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogCtx).pop(null),
              child: const Text('Отмена'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogCtx).pop(enabled),
              child: const Text('Применить'),
            ),
          ],
        ),
      ),
    );
    if (saved != null && context.mounted) {
      await ref
          .read(kernelProvider.notifier)
          .setSourceAdFilter(plugin.id, filterAds: saved);
    }
    return;
  }

  if (plugin.id == 'integration:streamer_overlay') {
    context.go(AppRoutes.streamer);
    return;
  }

  if (plugin.id == SystemUpdatePlugin.pluginId) {
    var autoCheck = (plugin.config['autoCheckOnStart'] as bool?) ?? true;
    var intervalHours =
        ((plugin.config['checkIntervalHours'] as int?) ?? 12).clamp(1, 72);
    final saved = await showDialog<({bool autoCheck, int intervalHours})?>(
      context: context,
      builder: (dialogCtx) => StatefulBuilder(
        builder: (_, setDialogState) => AlertDialog(
          title: const Text('Модуль обновлений'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Проверять обновления при запуске'),
                subtitle: const Text(
                  'Фоновая проверка свежих релизов на GitHub',
                ),
                value: autoCheck,
                onChanged: (v) => setDialogState(() => autoCheck = v),
              ),
              const SizedBox(height: 10),
              Text('Интервал автопроверки: каждые $intervalHours ч'),
              Slider(
                value: intervalHours.toDouble(),
                min: 1,
                max: 72,
                divisions: 71,
                label: '$intervalHours ч',
                onChanged: (v) =>
                    setDialogState(() => intervalHours = v.round()),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () {
                ref.read(systemUpdateControllerProvider.notifier).checkNow();
                Navigator.of(dialogCtx).pop(null);
              },
              child: const Text('Проверить сейчас'),
            ),
            TextButton(
              onPressed: () => Navigator.of(dialogCtx).pop(null),
              child: const Text('Отмена'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogCtx).pop((
                autoCheck: autoCheck,
                intervalHours: intervalHours,
              )),
              child: const Text('Применить'),
            ),
          ],
        ),
      ),
    );
    if (saved != null && context.mounted) {
      await ref.read(kernelProvider.notifier).updatePluginConfig(plugin.id, {
        'autoCheckOnStart': saved.autoCheck,
        'checkIntervalHours': saved.intervalHours,
      });
    }
    return;
  }

  if (plugin.id == 'dsp:equalizer') {
    await showEqualizerSheet(context);
    return;
  }

  if (plugin.id == CacheManagerPlugin.pluginId) {
    var autoClean = (plugin.config['autoCleanTempOnStart'] as bool?) ?? true;
    final saved = await showDialog<bool?>(
      context: context,
      builder: (dialogCtx) => StatefulBuilder(
        builder: (_, setDialogState) => AlertDialog(
          title: const Text('Менеджер кэша'),
          content: SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Автоочистка временных файлов при старте'),
            subtitle: const Text(
              'Удаляет только media-temp и старые установщики. Треки НЕ затрагиваются.',
            ),
            value: autoClean,
            onChanged: (v) => setDialogState(() => autoClean = v),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogCtx).pop(null),
              child: const Text('Отмена'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogCtx).pop(autoClean),
              child: const Text('Сохранить'),
            ),
          ],
        ),
      ),
    );
    if (saved != null && context.mounted) {
      await ref.read(kernelProvider.notifier).updatePluginConfig(plugin.id, {
        'autoCleanTempOnStart': saved,
      });
    }
    return;
  }

  if (plugin.id == BackupSchedulerPlugin.pluginId) {
    final saved = await showDialog<String?>(
      context: context,
      builder: (_) => _SingleFieldConfigDialog(
        title: 'Папка для авто-бэкапа',
        label: 'Путь к папке (оставьте пустым для Документы/OpenDeckBackups)',
        hint: r'C:\Users\root\OneDrive\OpenDeckBackups',
        initialValue: (plugin.config['targetDirectory'] as String?) ?? '',
      ),
    );
    if (saved != null && context.mounted) {
      await ref.read(kernelProvider.notifier).updatePluginConfig(plugin.id, {
        'targetDirectory': saved.trim(),
      });
    }
    return;
  }

  if (plugin.id == NetworkPolicyPlugin.pluginId) {
    final saved = await showDialog<String?>(
      context: context,
      builder: (_) => _SingleFieldConfigDialog(
        title: 'HTTP-прокси',
        label: 'Адрес прокси (пусто = прямое подключение)',
        hint: 'http://127.0.0.1:7890',
        initialValue: (plugin.config['proxyUrl'] as String?) ?? '',
      ),
    );
    if (saved != null && context.mounted) {
      await ref.read(kernelProvider.notifier).updatePluginConfig(plugin.id, {
        'proxyUrl': saved.trim(),
      });
    }
    return;
  }

  if (plugin.id == GlobalHotkeysPlugin.pluginId) {
    var enabled = (plugin.config['enabled'] as bool?) ?? true;
    final saved = await showDialog<bool?>(
      context: context,
      builder: (dialogCtx) => StatefulBuilder(
        builder: (_, setDialogState) => AlertDialog(
          title: const Text('Глобальные горячие клавиши'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Включить перехват клавиш (Windows)'),
                subtitle: const Text(
                  'Media Play/Pause/Next/Prev и Ctrl+Alt+Space/←/→/M',
                ),
                value: enabled,
                onChanged: (v) => setDialogState(() => enabled = v),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogCtx).pop(null),
              child: const Text('Отмена'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogCtx).pop(enabled),
              child: const Text('Сохранить'),
            ),
          ],
        ),
      ),
    );
    if (saved != null && context.mounted) {
      await ref
          .read(kernelProvider.notifier)
          .updatePluginConfig(plugin.id, {'enabled': saved});
    }
    return;
  }

  if (plugin.id == DiscordRpcPlugin.pluginId) {
    final saved = await showDialog<String?>(
      context: context,
      builder: (_) => _SingleFieldConfigDialog(
        title: 'Discord Rich Presence',
        label: 'Discord Application ID (пусто = отключено)',
        hint: '123456789012345678',
        initialValue: (plugin.config['applicationId'] as String?) ?? '',
      ),
    );
    if (saved != null && context.mounted) {
      await ref
          .read(kernelProvider.notifier)
          .updatePluginConfig(plugin.id, {'applicationId': saved.trim()});
    }
    return;
  }

  if (plugin.id == 'integration:lastfm_scrobbler') {
    final saved = await showDialog<Map<String, String>?>(
      context: context,
      builder: (_) => _LastFmConfigDialog(
        apiKey: (plugin.config['apiKey'] as String?) ?? '',
        apiSecret: (plugin.config['apiSecret'] as String?) ?? '',
        sessionKey: (plugin.config['sessionKey'] as String?) ?? '',
      ),
    );
    if (saved != null && context.mounted) {
      await ref
          .read(kernelProvider.notifier)
          .updatePluginConfig(plugin.id, saved);
    }
  }
}

class _SingleFieldConfigDialog extends StatefulWidget {
  const _SingleFieldConfigDialog({
    required this.title,
    required this.label,
    required this.initialValue,
    this.hint,
    this.maxLines = 1,
  });

  final String title;
  final String label;
  final String initialValue;
  final String? hint;
  final int maxLines;

  @override
  State<_SingleFieldConfigDialog> createState() =>
      _SingleFieldConfigDialogState();
}

class _SingleFieldConfigDialogState extends State<_SingleFieldConfigDialog> {
  late final TextEditingController _ctrl = TextEditingController(
    text: widget.initialValue,
  );

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: TextField(
        controller: _ctrl,
        maxLines: widget.maxLines,
        decoration: InputDecoration(
          labelText: widget.label,
          hintText: widget.hint,
          border: const OutlineInputBorder(),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(null),
          child: const Text('Отмена'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_ctrl.text),
          child: const Text('Сохранить'),
        ),
      ],
    );
  }
}

class _LastFmConfigDialog extends StatefulWidget {
  const _LastFmConfigDialog({
    required this.apiKey,
    required this.apiSecret,
    required this.sessionKey,
  });

  final String apiKey;
  final String apiSecret;
  final String sessionKey;

  @override
  State<_LastFmConfigDialog> createState() => _LastFmConfigDialogState();
}

class _LastFmConfigDialogState extends State<_LastFmConfigDialog> {
  late final TextEditingController _keyCtrl = TextEditingController(
    text: widget.apiKey,
  );
  late final TextEditingController _secretCtrl = TextEditingController(
    text: widget.apiSecret,
  );
  late final TextEditingController _sessionCtrl = TextEditingController(
    text: widget.sessionKey,
  );

  @override
  void dispose() {
    _keyCtrl.dispose();
    _secretCtrl.dispose();
    _sessionCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Настройки Last.fm Скробблера'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _keyCtrl,
              decoration: const InputDecoration(
                labelText: 'Last.fm API Key',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _secretCtrl,
              obscureText: true,
              decoration: const InputDecoration(
                labelText: 'API Secret',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _sessionCtrl,
              obscureText: true,
              decoration: const InputDecoration(
                labelText: 'Session Key',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(null),
          child: const Text('Отмена'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(<String, String>{
            'apiKey': _keyCtrl.text.trim(),
            'apiSecret': _secretCtrl.text.trim(),
            'sessionKey': _sessionCtrl.text.trim(),
          }),
          child: const Text('Сохранить'),
        ),
      ],
    );
  }
}
