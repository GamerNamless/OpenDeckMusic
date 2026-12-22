import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:opendeck_music_source_api/music_source_api.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/di/database_provider.dart';
import '../../core/di/kernel_provider.dart';
import '../../core/logging/app_logger.dart';
import '../../core/router/app_router.dart';
import '../../core/theme/app_theme.dart';
import '../../core/update/update_checker.dart';
import '../../domain/usecases/export_library.dart';
import '../../domain/usecases/import_library.dart';
import 'widgets/log_viewer_card.dart';

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  final ScrollController _scrollController = ScrollController();
  final GlobalKey _logsSectionKey = GlobalKey();

  bool _includeEncryptedTokens = false;
  bool _backupBusy = false;
  String? _backupStatus;
  bool _checkingUpdates = false;
  UpdateCheckResult? _updateResult;

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _scrollToLogs() {
    final ctx = _logsSectionKey.currentContext;
    if (ctx != null) {
      Scrollable.ensureVisible(
        ctx,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOutCubic,
      );
    }
  }

  Future<void> _handleCheckUpdates() async {
    setState(() => _checkingUpdates = true);
    try {
      final result = await ref.read(updateCheckerProvider).checkForUpdates();
      ref.read(appLogHubProvider).info(
        'Updates',
        result.message ?? 'Проверка обновлений завершена (${result.status.name})',
      );
      if (mounted) {
        setState(() => _updateResult = result);
      }
    } catch (error, stack) {
      ref.read(appLogHubProvider).error(
        'Updates',
        'Ошибка проверки обновлений',
        error: error,
        stackTrace: stack,
      );
    } finally {
      if (mounted) setState(() => _checkingUpdates = false);
    }
  }

  Future<void> _handleExport() async {
    String? passphrase;
    if (_includeEncryptedTokens) {
      passphrase = await _promptPassphrase(
        title: 'Пароль для шифрования токенов',
        hint: 'Придумайте пароль для защиты OAuth-токенов в архиве',
      );
      if (passphrase == null || passphrase.isEmpty) return;
    }

    setState(() {
      _backupBusy = true;
      _backupStatus = null;
    });
    try {
      final kernel = await ref.read(kernelProvider.future);
      final isar = await ref.read(isarServiceProvider.future);
      final exportDir = await getApplicationDocumentsDirectory();

      final result = await ExportLibraryUseCase(
        context: kernel.context,
        isar: isar,
      ).execute(
        outputDirectory: exportDir,
        includeEncryptedTokens: _includeEncryptedTokens,
        passphrase: passphrase,
        shareFile: true,
      );

      ref.read(appLogHubProvider).info(
        'Backup',
        'Экспорт ZIP завершён: ${result.tracksCount} треков, '
            '${result.audioFilesCount} аудиофайлов.',
      );

      if (mounted) {
        setState(() {
          _backupStatus =
              'Экспортировано: ${result.tracksCount} треков, '
              '${result.audioFilesCount} аудиофайлов → ${result.zipFile.path}';
        });
      }
    } catch (error, stack) {
      ref.read(appLogHubProvider).error(
        'Backup',
        'Ошибка экспорта ZIP',
        error: error,
        stackTrace: stack,
      );
      if (mounted) {
        setState(() => _backupStatus = 'Ошибка экспорта: $error');
      }
    } finally {
      if (mounted) setState(() => _backupBusy = false);
    }
  }

  Future<void> _handleImport() async {
    final pathController = TextEditingController();
    final passController = TextEditingController();
    final result = await showDialog<({String path, String passphrase})?>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        title: const Text('Импорт библиотеки из ZIP'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: pathController,
              decoration: const InputDecoration(
                labelText: 'Путь к music_backup_*.zip',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: passController,
              obscureText: true,
              decoration: const InputDecoration(
                labelText: 'Пароль токенов (если экспортировались)',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(null),
            child: const Text('Отмена'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogCtx).pop((
              path: pathController.text.trim(),
              passphrase: passController.text,
            )),
            child: const Text('Импортировать'),
          ),
        ],
      ),
    );
    pathController.dispose();
    passController.dispose();

    if (result == null || result.path.isEmpty) return;

    setState(() {
      _backupBusy = true;
      _backupStatus = null;
    });
    try {
      final kernel = await ref.read(kernelProvider.future);
      final isar = await ref.read(isarServiceProvider.future);
      final cacheDir = await ref.read(cacheDirectoryProvider.future);

      final summary = await ImportLibraryUseCase(
        context: kernel.context,
        isar: isar,
      ).execute(
        zipFile: File(result.path),
        targetCacheDirectory: cacheDir,
        passphrase: result.passphrase.isEmpty ? null : result.passphrase,
      );

      ref.read(appLogHubProvider).info(
        'Backup',
        'Импорт ZIP завершён: ${summary.tracksImported} треков, '
            '${summary.audioFilesRestored} файлов кэша.',
      );

      if (mounted) {
        setState(() {
          _backupStatus =
              'Импортировано: ${summary.tracksImported} треков, '
              '${summary.playlistsImported} плейлистов, '
              '${summary.audioFilesRestored} файлов кэша, '
              '${summary.tokensRestored} токенов.';
        });
      }
    } catch (error, stack) {
      ref.read(appLogHubProvider).error(
        'Backup',
        'Ошибка импорта ZIP',
        error: error,
        stackTrace: stack,
      );
      if (mounted) {
        setState(() => _backupStatus = 'Ошибка импорта: $error');
      }
    } finally {
      if (mounted) setState(() => _backupBusy = false);
    }
  }

  Future<void> _openPluginConfigDialog(ManagedPluginInfo plugin) async {
    if (plugin.id == 'dsp:visualizer') {
      final currentBands = (plugin.config['bandCount'] as int?) ?? 32;
      var selectedBands = currentBands;
      final saved = await showDialog<int?>(
        context: context,
        builder: (dialogCtx) => StatefulBuilder(
          builder: (context, setDialogState) => AlertDialog(
            title: const Text('Настройки dsp:visualizer'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Количество полос FFT-эквалайзера:'),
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
      if (saved != null) {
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
      final ctrl = TextEditingController(text: currentDirs);
      final saved = await showDialog<String?>(
        context: context,
        builder: (dialogCtx) => AlertDialog(
          title: const Text('Папки локальной музыки'),
          content: TextField(
            controller: ctrl,
            maxLines: 4,
            decoration: const InputDecoration(
              labelText: 'Пути к папкам (по одному на строку)',
              hintText: r'C:\Users\root\Music',
              border: OutlineInputBorder(),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogCtx).pop(null),
              child: const Text('Отмена'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogCtx).pop(ctrl.text),
              child: const Text('Сохранить'),
            ),
          ],
        ),
      );
      ctrl.dispose();
      if (saved != null) {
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
      final ctrl = TextEditingController(
        text: (plugin.config['clientId'] as String?) ?? '',
      );
      final saved = await showDialog<String?>(
        context: context,
        builder: (dialogCtx) => AlertDialog(
          title: const Text('Настройки Spotify PKCE'),
          content: TextField(
            controller: ctrl,
            decoration: const InputDecoration(
              labelText: 'Spotify Client ID (без client_secret)',
              border: OutlineInputBorder(),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogCtx).pop(null),
              child: const Text('Отмена'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogCtx).pop(ctrl.text.trim()),
              child: const Text('Сохранить'),
            ),
          ],
        ),
      );
      ctrl.dispose();
      if (saved != null && saved.isNotEmpty) {
        await ref
            .read(kernelProvider.notifier)
            .updatePluginConfig(plugin.id, {'clientId': saved});
      }
    }
  }

  Future<String?> _promptPassphrase({
    required String title,
    required String hint,
  }) async {
    final controller = TextEditingController();
    try {
      return await showDialog<String?>(
        context: context,
        builder: (dialogCtx) => AlertDialog(
          title: Text(title),
          content: TextField(
            controller: controller,
            obscureText: true,
            decoration: InputDecoration(
              labelText: hint,
              border: const OutlineInputBorder(),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogCtx).pop(null),
              child: const Text('Отмена'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogCtx).pop(controller.text),
              child: const Text('Продолжить'),
            ),
          ],
        ),
      );
    } finally {
      controller.dispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    final appearance = ref.watch(appearanceProvider);
    final appearanceNotifier = ref.read(appearanceProvider.notifier);
    final kernelAsync = ref.watch(kernelProvider);
    final logs = ref.watch(appLogsProvider);
    final errorCount = logs.where((e) => e.level == AppLogLevel.error).length;
    final tokens = context.tokens;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Настройки'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: ActionChip(
              key: const Key('settings-jump-logs'),
              avatar: Icon(
                Icons.terminal_rounded,
                size: 16,
                color: errorCount > 0
                    ? Theme.of(context).colorScheme.error
                    : tokens.accent,
              ),
              label: Text(errorCount > 0 ? 'Логи ($errorCount)' : 'Логи'),
              onPressed: _scrollToLogs,
            ),
          ),
        ],
      ),
      body: SingleChildScrollView(
        key: const Key('settings-list-view'),
        controller: _scrollController,
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
          // 1. Appearance & Colors
          Text(
            'Оформление и цвета',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Тема интерфейса',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Базовая тёмная палитра или чистый чёрный фон AMOLED.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 14),
                  SegmentedButton<AppThemeMode>(
                    segments: [
                      for (final mode in AppThemeMode.values)
                        ButtonSegment<AppThemeMode>(
                          value: mode,
                          label: Text(mode.label),
                          icon: Icon(
                            mode == AppThemeMode.dark
                                ? Icons.dark_mode_outlined
                                : Icons.contrast_rounded,
                          ),
                        ),
                    ],
                    selected: {appearance.mode},
                    onSelectionChanged: (selection) {
                      appearanceNotifier.setMode(selection.first);
                    },
                  ),
                  const SizedBox(height: 18),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Акцентный цвет и градиент эквалайзера',
                          style: Theme.of(context).textTheme.titleMedium
                              ?.copyWith(fontSize: 14),
                        ),
                      ),
                      TextButton(
                        key: const Key('appearance-reset-btn'),
                        onPressed: appearanceNotifier.resetDefaults,
                        child: const Text('Сбросить'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      for (final preset in AccentPreset.presets)
                        _AccentSwatch(
                          preset: preset,
                          selected: appearance.accentId == preset.id,
                          onTap: () {
                            appearanceNotifier.selectAccentPreset(preset);
                            ref.read(appLogHubProvider).info(
                              'Theme',
                              'Выбрана палитра: ${preset.name}',
                            );
                          },
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  SwitchListTile(
                    key: const Key('appearance-fft-switch'),
                    contentPadding: EdgeInsets.zero,
                    title: const Text('FFT-визуализация в плеере'),
                    subtitle: const Text(
                      'Отрисовка спектра 60 FPS через Rust DSP',
                    ),
                    value: appearance.showFftVisualizer,
                    onChanged: appearanceNotifier.setShowFftVisualizer,
                  ),
                  SwitchListTile(
                    key: const Key('appearance-compact-mini-switch'),
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Компактный mini-player'),
                    subtitle: const Text('Уменьшенная высота панели плеера'),
                    value: appearance.compactMiniPlayer,
                    onChanged: appearanceNotifier.setCompactMiniPlayer,
                  ),
                ],
              ),
            ),
          ),

          // 2. Streaming Services & Per-Source Ad Filters
          const SizedBox(height: 20),
          Text('Сервисы', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 12),
          Card(
            child: ListTile(
              key: const Key('settings-open-auth'),
              leading: Icon(Icons.key_rounded, color: tokens.accent),
              title: const Text('Подключение музыкальных сервисов'),
              subtitle: const Text(
                'Яндекс.Музыка, YouTube Music, Spotify (OAuth PKCE)',
              ),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => context.push(AppRoutes.auth),
            ),
          ),
          if (kernelAsync.value != null &&
              kernelAsync.value!.sourceAdFilterStates.isNotEmpty) ...[
            const SizedBox(height: 12),
            Card(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                      child: Text(
                        'Фильтр рекламы в рекомендациях',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                    for (final entry
                        in kernelAsync.value!.sourceAdFilterStates.entries)
                      Builder(
                        builder: (context) {
                          final source = kernelAsync.value!.context
                              .tryGet<MusicSource>(entry.key);
                          final label = source?.displayName ?? entry.key;
                          return SwitchListTile(
                            key: Key('ad-filter-switch-${entry.key}'),
                            title: Text(label),
                            subtitle: Text(
                              entry.value
                                  ? 'Реклама и промо отфильтровываются плагином'
                                  : 'Фильтр отключён (filterAds: false)',
                            ),
                            value: entry.value,
                            onChanged: (enabled) {
                              ref
                                  .read(kernelProvider.notifier)
                                  .setSourceAdFilter(
                                    entry.key,
                                    filterAds: enabled,
                                  );
                            },
                          );
                        },
                      ),
                  ],
                ),
              ),
            ),
          ],

          // 3. Full Plugin Manager
          const SizedBox(height: 20),
          Text(
            'Ядро и управление плагинами',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 12),
          kernelAsync.when(
            loading: () => const Card(
              child: Padding(
                padding: EdgeInsets.all(20),
                child: Center(child: CircularProgressIndicator()),
              ),
            ),
            error: (error, _) => Card(
              child: ListTile(
                leading: const Icon(Icons.error_outline_rounded),
                title: const Text('Ошибка загрузки профиля ядра'),
                subtitle: Text('$error'),
              ),
            ),
            data: (kernel) => Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Icon(
                            Icons.extension_rounded,
                            color: tokens.accent,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Профиль: ${kernel.profile.name}',
                                style: Theme.of(context).textTheme.titleMedium,
                              ),
                              const SizedBox(height: 2),
                              Text(
                                '${kernel.mountedPluginIds.length}/${kernel.plugins.length} актив. • '
                                '${kernel.providedServices.length} сервисов',
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Text(
                      kernel.stubProbeLabel != null
                          ? 'Сервис stub:probe активен (${kernel.stubProbeLabel})'
                          : 'Сервис stub:probe демонтирован (ресурсы освобождены)',
                      key: const Key('kernel-stub-status'),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    const SizedBox(height: 10),
                    FilledButton.tonalIcon(
                      key: const Key('kernel-stub-toggle'),
                      onPressed: () {
                        ref.read(kernelProvider.notifier).toggleStubPlugin();
                      },
                      icon: Icon(
                        kernel.isStubMounted
                            ? Icons.power_settings_new_rounded
                            : Icons.play_arrow_rounded,
                      ),
                      label: Text(
                        kernel.isStubMounted
                            ? 'Демонтировать dev:stub_probe'
                            : 'Смонтировать dev:stub_probe',
                      ),
                    ),
                    const Divider(height: 24),
                    for (final plugin in kernel.plugins)
                      _PluginManagerRow(
                        plugin: plugin,
                        onToggle: plugin.isRegistered
                            ? (enabled) => ref
                                  .read(kernelProvider.notifier)
                                  .setPluginEnabled(plugin.id, enabled: enabled)
                            : null,
                        onReload: plugin.isMounted
                            ? () => ref
                                  .read(kernelProvider.notifier)
                                  .reloadPlugin(plugin.id)
                            : null,
                        onConfigure: _hasConfigDialog(plugin.id)
                            ? () => _openPluginConfigDialog(plugin)
                            : null,
                      ),
                  ],
                ),
              ),
            ),
          ),

          // 4. Event & Error Logs
          const SizedBox(height: 20),
          Text(
            'Диагностика и логи',
            key: _logsSectionKey,
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 12),
          const LogViewerCard(),

          // 5. Library Backup (ZIP)
          const SizedBox(height: 20),
          Text(
            'Перенос библиотеки (ZIP)',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Кроссплатформенный бэкап (JSON + кэш)',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Экспорт треков, плейлистов, лайков и оффлайн-кэша без '
                    'бинарных файлов Isar. При импорте пути localPath '
                    'автоматически адаптируются под новое устройство.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 8),
                  CheckboxListTile(
                    key: const Key('backup-include-tokens-checkbox'),
                    contentPadding: EdgeInsets.zero,
                    value: _includeEncryptedTokens,
                    onChanged: _backupBusy
                        ? null
                        : (val) {
                            setState(
                              () => _includeEncryptedTokens = val ?? false,
                            );
                          },
                    title: const Text('Включить токены авторизации (шифрованно)'),
                    subtitle: const Text(
                      'Защищается паролем (PBKDF2 + HMAC-SHA256)',
                    ),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      FilledButton.icon(
                        key: const Key('backup-export-btn'),
                        onPressed: _backupBusy ? null : _handleExport,
                        icon: const Icon(Icons.archive_outlined),
                        label: const Text('Экспорт ZIP'),
                      ),
                      OutlinedButton.icon(
                        key: const Key('backup-import-btn'),
                        onPressed: _backupBusy ? null : _handleImport,
                        icon: const Icon(Icons.unarchive_outlined),
                        label: const Text('Импорт ZIP'),
                      ),
                    ],
                  ),
                  if (_backupStatus != null) ...[
                    const SizedBox(height: 12),
                    Text(
                      _backupStatus!,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ],
              ),
            ),
          ),

          // 6. Updates
          const SizedBox(height: 20),
          Text('Обновления', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.system_update_rounded, color: tokens.accent),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'Версия ${UpdateChecker.currentAppVersion}',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                      ),
                      FilledButton.tonal(
                        key: const Key('settings-check-updates'),
                        onPressed:
                            _checkingUpdates ? null : _handleCheckUpdates,
                        child: _checkingUpdates
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Text('Проверить'),
                      ),
                    ],
                  ),
                  if (_updateResult != null) ...[
                    const SizedBox(height: 10),
                    Text(
                      _updateResult!.message ?? '',
                      key: const Key('settings-update-message'),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    if (_updateResult!.status == UpdateStatus.updateAvailable &&
                        _updateResult!.downloadUrl != null) ...[
                      const SizedBox(height: 10),
                      OutlinedButton.icon(
                        onPressed: () => launchUrl(
                          _updateResult!.downloadUrl!,
                          mode: LaunchMode.externalApplication,
                        ),
                        icon: const Icon(Icons.download_rounded),
                        label: Text('Скачать ${_updateResult!.latestVersion}'),
                      ),
                    ],
                  ],
                ],
              ),
            ),
          ),
        ],
        ),
      ),
    );
  }

  static bool _hasConfigDialog(String pluginId) => const <String>{
    'dsp:visualizer',
    'music_source:local_files',
    'music_source:spotify',
  }.contains(pluginId);
}

class _AccentSwatch extends StatelessWidget {
  const _AccentSwatch({
    required this.preset,
    required this.selected,
    required this.onTap,
  });

  final AccentPreset preset;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;

    return InkWell(
      key: Key('accent-preset-${preset.id}'),
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: tokens.surfaceElevated,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected ? preset.primary : tokens.borderSubtle,
            width: selected ? 2 : 1,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 18,
              height: 18,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: LinearGradient(
                  colors: [preset.primary, preset.secondary],
                ),
              ),
              child: selected
                  ? const Icon(
                      Icons.check_rounded,
                      size: 13,
                      color: Color(0xFF0E0F12),
                    )
                  : null,
            ),
            const SizedBox(width: 8),
            Text(
              preset.name,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: selected ? tokens.textPrimary : tokens.textSecondary,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PluginManagerRow extends StatelessWidget {
  const _PluginManagerRow({
    required this.plugin,
    required this.onToggle,
    required this.onReload,
    required this.onConfigure,
  });

  final ManagedPluginInfo plugin;
  final ValueChanged<bool>? onToggle;
  final VoidCallback? onReload;
  final VoidCallback? onConfigure;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final configSummary = plugin.config.isEmpty
        ? 'Конфиг по умолчанию'
        : plugin.config.entries.map((e) => '${e.key}: ${e.value}').join(', ');

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              color: plugin.isMounted
                  ? tokens.accentSecondary
                  : tokens.textSecondary,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  plugin.version != null
                      ? '${plugin.id}  v${plugin.version}'
                      : plugin.id,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                    fontSize: 13,
                  ),
                ),
                Text(
                  configSummary,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    fontSize: 11,
                  ),
                ),
              ],
            ),
          ),
          if (onConfigure != null)
            IconButton(
              key: Key('plugin-config-${plugin.id}'),
              tooltip: 'Настроить плагин',
              visualDensity: VisualDensity.compact,
              constraints: const BoxConstraints.tightFor(width: 34, height: 34),
              padding: EdgeInsets.zero,
              onPressed: onConfigure,
              icon: const Icon(Icons.tune_rounded, size: 18),
            ),
          if (onReload != null)
            IconButton(
              key: Key('plugin-reload-${plugin.id}'),
              tooltip: 'Перезагрузить плагин',
              visualDensity: VisualDensity.compact,
              constraints: const BoxConstraints.tightFor(width: 34, height: 34),
              padding: EdgeInsets.zero,
              onPressed: onReload,
              icon: const Icon(Icons.refresh_rounded, size: 18),
            ),
          Switch(
            key: Key('plugin-switch-${plugin.id}'),
            value: plugin.isMounted,
            onChanged: onToggle,
          ),
        ],
      ),
    );
  }
}
