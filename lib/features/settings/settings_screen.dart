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
import '../../core/plugins/plugin_catalog.dart';
import '../../core/router/app_router.dart';
import '../../core/theme/app_theme.dart';
import '../../core/update/update_checker.dart';
import '../../domain/usecases/export_library.dart';
import '../../domain/usecases/import_library.dart';
import '../auth/auth_controller.dart';
import '../plugins/plugin_config_dialogs.dart';
import '../../shared/widgets/smooth_animations.dart';
import 'widgets/log_viewer_card.dart';

enum _SettingsSection { all, general, visibilityAndPlugins, diagnostics }

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  final ScrollController _scrollController = ScrollController();
  final GlobalKey _logsSectionKey = GlobalKey();

  _SettingsSection _activeSection = _SettingsSection.all;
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
    if (_activeSection != _SettingsSection.all &&
        _activeSection != _SettingsSection.diagnostics) {
      setState(() => _activeSection = _SettingsSection.diagnostics);
      return;
    }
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
    final authAsync = ref.watch(authControllerProvider);
    final visibility = ref.watch(pluginVisibilityProvider);
    final visibilityNotifier = ref.read(pluginVisibilityProvider.notifier);
    final logs = ref.watch(appLogsProvider);
    final errorCount = logs.where((e) => e.level == AppLogLevel.error).length;
    final tokens = context.tokens;

    final showGeneral =
        _activeSection == _SettingsSection.all ||
        _activeSection == _SettingsSection.general;
    final showPluginsSection =
        _activeSection == _SettingsSection.all ||
        _activeSection == _SettingsSection.visibilityAndPlugins;
    final showDiagnostics =
        _activeSection == _SettingsSection.all ||
        _activeSection == _SettingsSection.diagnostics;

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
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
          // Settings sub-tabs for quick switching (incl. dedicated Visibility & Plugins tab)
          Wrap(
            key: const Key('settings-section-tabs'),
            spacing: 6,
            runSpacing: 6,
            children: [
              ChoiceChip(
                key: const Key('settings-tab-all'),
                label: const Text('Все'),
                selected: _activeSection == _SettingsSection.all,
                onSelected: (_) =>
                    setState(() => _activeSection = _SettingsSection.all),
              ),
              ChoiceChip(
                key: const Key('settings-tab-general'),
                label: const Text('Сервисы и тема'),
                selected: _activeSection == _SettingsSection.general,
                onSelected: (_) =>
                    setState(() => _activeSection = _SettingsSection.general),
              ),
              ChoiceChip(
                key: const Key('settings-tab-plugins'),
                avatar: const Icon(Icons.visibility_outlined, size: 16),
                label: const Text('Видимость и плагины'),
                selected:
                    _activeSection == _SettingsSection.visibilityAndPlugins,
                onSelected: (_) => setState(
                  () => _activeSection = _SettingsSection.visibilityAndPlugins,
                ),
              ),
              ChoiceChip(
                key: const Key('settings-tab-diagnostics'),
                avatar: const Icon(Icons.terminal_rounded, size: 16),
                label: Text(errorCount > 0 ? 'Логи ($errorCount)' : 'Логи и бэкап'),
                selected: _activeSection == _SettingsSection.diagnostics,
                onSelected: (_) => setState(
                  () => _activeSection = _SettingsSection.diagnostics,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          SmoothEntrance(
            key: ValueKey<_SettingsSection>(_activeSection),
            duration: const Duration(milliseconds: 190),
            slideY: 6.0,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
          if (showGeneral) ...[
          // 1. Streaming Services & Per-Source Ad Filters (moved from WaveScreen)
          Text('Сервисы', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  tokens.accent.withValues(alpha: 0.22),
                  tokens.surfaceElevated,
                  tokens.surface,
                ],
              ),
              border: Border.all(color: tokens.borderSubtle),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.waves_rounded, color: tokens.accent, size: 24),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Единый поток рекомендаций',
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  'Подключите аккаунты Яндекс.Музыки, YouTube Music и Spotify — '
                  'рекомендации объединяются в round-robin поток без рекламы.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: 14),
                FilledButton.icon(
                  key: const Key('settings-open-auth'),
                  onPressed: () => context.push(AppRoutes.auth),
                  icon: const Icon(Icons.link_rounded),
                  label: const Text('Подключить сервисы'),
                ),
                const SizedBox(height: 14),
                authAsync.when(
                  loading: () => const SizedBox(
                    height: 28,
                    child: Center(
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  ),
                  error: (_, _) => const SizedBox.shrink(),
                  data: (services) => Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      for (final service in services)
                        _SettingsServiceBadge(
                          name: service.displayName,
                          status: service.isConnected
                              ? 'Подключён'
                              : 'Не подключён',
                          connected: service.isConnected,
                          onTap: () => context.push(AppRoutes.auth),
                        ),
                    ],
                  ),
                ),
              ],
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

          // 2. Appearance & Colors
          const SizedBox(height: 20),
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
                  const SizedBox(height: 14),
                  Text(
                    'Масштаб интерфейса',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontSize: 13.5,
                    ),
                  ),
                  const SizedBox(height: 8),
                  SegmentedButton<UiScalePreset>(
                    key: const Key('appearance-scale-selector'),
                    segments: [
                      for (final preset in UiScalePreset.values)
                        ButtonSegment<UiScalePreset>(
                          value: preset,
                          label: Text(preset.label),
                        ),
                    ],
                    selected: {appearance.uiScale},
                    onSelectionChanged: (selection) {
                      appearanceNotifier.setUiScale(selection.first);
                    },
                  ),
                  const SizedBox(height: 10),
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

          ],

          // 3. Visibility & Plugin Manager
          if (showPluginsSection) ...[
          const SizedBox(height: 20),
          Text(
            'Отображение вкладок и плагинов',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 12),
          Card(
            key: const Key('settings-visibility-card'),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SwitchListTile(
                    key: const Key('settings-show-plugins-tab'),
                    title: const Text('Показывать вкладку «Плагины» в меню'),
                    subtitle: const Text(
                      'Отдельная вкладка со списком всех встроенных плагинов и их описанием',
                    ),
                    value: visibility.showPluginsTab,
                    onChanged: visibilityNotifier.setShowPluginsTab,
                  ),
                  SwitchListTile(
                    key: const Key('settings-show-plugins-in-settings'),
                    title: const Text('Показывать панель плагинов в Настройках'),
                    subtitle: const Text(
                      'Можно скрыть технический список плагинов, чтобы настройки были компактнее',
                    ),
                    value: visibility.showPluginsInSettings,
                    onChanged: visibilityNotifier.setShowPluginsInSettings,
                  ),
                  SwitchListTile(
                    key: const Key('settings-hide-debug-plugins'),
                    title: const Text('Скрывать отладочные плагины (dev:*)'),
                    subtitle: const Text(
                      'Скрывает служебный зонд ядра из списков без его отключения',
                    ),
                    value: visibility.hideDebugPlugins,
                    onChanged: visibilityNotifier.setHideDebugPlugins,
                  ),
                  SwitchListTile(
                    key: const Key('settings-show-hidden-plugins'),
                    title: Text(
                      'Показывать скрытые плагины (${visibility.hiddenPluginIds.length})',
                    ),
                    subtitle: const Text(
                      'Отображать скрытые вручную плагины с пометкой «Скрыт»',
                    ),
                    value: visibility.showHiddenPlugins,
                    onChanged: visibilityNotifier.setShowHiddenPlugins,
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
                    child: Wrap(
                      spacing: 10,
                      runSpacing: 8,
                      children: [
                        FilledButton.tonalIcon(
                          key: const Key('settings-open-plugins-page'),
                          onPressed: () => context.go(AppRoutes.plugins),
                          icon: const Icon(Icons.extension_rounded, size: 18),
                          label: const Text('Открыть вкладку «Плагины»'),
                        ),
                        if (visibility.hiddenPluginIds.isNotEmpty ||
                            visibility.hideDebugPlugins)
                          OutlinedButton.icon(
                            key: const Key('settings-unhide-all-plugins'),
                            onPressed: visibilityNotifier.unhideAll,
                            icon: const Icon(Icons.visibility_rounded, size: 18),
                            label: const Text('Показать все скрытые'),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),

          if (visibility.showPluginsInSettings) ...[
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
            data: (kernel) {
              final visiblePlugins = kernel.plugins
                  .where((p) => visibility.isVisibleInList(p.id))
                  .toList();
              final hiddenCount = kernel.plugins.length - visiblePlugins.length;

              return Card(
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
                                  '${kernel.providedServices.length} сервисов'
                                  '${hiddenCount > 0 ? ' • скрыто: $hiddenCount' : ''}',
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      if (!visibility.hideDebugPlugins) ...[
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
                      ],
                      const Divider(height: 24),
                      for (final plugin in visiblePlugins)
                        _PluginManagerRow(
                          plugin: plugin,
                          descriptor: PluginCatalog.describe(plugin.id),
                          isHidden: visibility.isHidden(plugin.id),
                          onToggle: plugin.isRegistered
                              ? (enabled) => ref
                                    .read(kernelProvider.notifier)
                                    .setPluginEnabled(
                                      plugin.id,
                                      enabled: enabled,
                                    )
                              : null,
                          onToggleHidden: () =>
                              visibilityNotifier.togglePluginHidden(plugin.id),
                          onReload: plugin.isMounted
                              ? () => ref
                                    .read(kernelProvider.notifier)
                                    .reloadPlugin(plugin.id)
                              : null,
                          onConfigure:
                              PluginCatalog.describe(plugin.id).isConfigurable
                              ? () => openPluginConfigDialog(
                                    context,
                                    ref,
                                    plugin,
                                  )
                              : null,
                        ),
                    ],
                  ),
                ),
              );
            },
          ),
          ],
          ],

          // 4. Event & Error Logs + Backup + Updates
          if (showDiagnostics) ...[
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
              ],
            ),
          ),
        ],
        ),
      ),
    );
  }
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
      borderRadius: BorderRadius.circular(10),
      child: AnimatedScale(
        scale: selected ? 1.03 : 1.0,
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOutCubic,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
          decoration: BoxDecoration(
            color: tokens.surfaceElevated,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: selected ? preset.primary : tokens.borderSubtle,
              width: selected ? 2 : 1,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 16,
                height: 16,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: LinearGradient(
                    colors: [preset.primary, preset.secondary],
                  ),
                ),
                child: AnimatedIconPop(
                  child: selected
                      ? const Icon(
                          Icons.check_rounded,
                          key: ValueKey<bool>(true),
                          size: 12,
                          color: Color(0xFF0E0F12),
                        )
                      : const SizedBox.shrink(key: ValueKey<bool>(false)),
                ),
              ),
              const SizedBox(width: 7),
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
      ),
    );
  }
}

class _PluginManagerRow extends StatelessWidget {
  const _PluginManagerRow({
    required this.plugin,
    required this.descriptor,
    required this.isHidden,
    required this.onToggle,
    required this.onToggleHidden,
    required this.onReload,
    required this.onConfigure,
  });

  final ManagedPluginInfo plugin;
  final PluginDescriptor descriptor;
  final bool isHidden;
  final ValueChanged<bool>? onToggle;
  final VoidCallback onToggleHidden;
  final VoidCallback? onReload;
  final VoidCallback? onConfigure;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;

    return Opacity(
      opacity: isHidden ? 0.58 : 1.0,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 5),
              child: Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: plugin.isMounted
                      ? tokens.accentSecondary
                      : tokens.textSecondary,
                  shape: BoxShape.circle,
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    isHidden ? '${descriptor.title} (скрыт)' : descriptor.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                      fontSize: 13,
                    ),
                  ),
                  Text(
                    descriptor.description,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      fontSize: 11,
                    ),
                  ),
                ],
              ),
            ),
            IconButton(
              key: Key('settings-hide-plugin-${plugin.id}'),
              tooltip: isHidden ? 'Показать плагин' : 'Скрыть плагин',
              visualDensity: VisualDensity.compact,
              constraints: const BoxConstraints.tightFor(width: 32, height: 32),
              padding: EdgeInsets.zero,
              onPressed: onToggleHidden,
              icon: Icon(
                isHidden
                    ? Icons.visibility_rounded
                    : Icons.visibility_off_outlined,
                size: 17,
              ),
            ),
            if (onConfigure != null)
              IconButton(
                key: Key('plugin-config-${plugin.id}'),
                tooltip: 'Настроить плагин',
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints.tightFor(
                  width: 32,
                  height: 32,
                ),
                padding: EdgeInsets.zero,
                onPressed: onConfigure,
                icon: const Icon(Icons.tune_rounded, size: 17),
              ),
            if (onReload != null)
              IconButton(
                key: Key('plugin-reload-${plugin.id}'),
                tooltip: 'Перезагрузить плагин',
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints.tightFor(
                  width: 32,
                  height: 32,
                ),
                padding: EdgeInsets.zero,
                onPressed: onReload,
                icon: const Icon(Icons.refresh_rounded, size: 17),
              ),
            Switch(
              key: Key('plugin-switch-${plugin.id}'),
              value: plugin.isMounted,
              onChanged: onToggle,
            ),
          ],
        ),
      ),
    );
  }
}

class _SettingsServiceBadge extends StatelessWidget {
  const _SettingsServiceBadge({
    required this.name,
    required this.status,
    required this.connected,
    required this.onTap,
  });

  final String name;
  final String status;
  final bool connected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: tokens.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: connected
                ? tokens.accentSecondary.withValues(alpha: 0.45)
                : tokens.borderSubtle,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                color: connected ? tokens.accentSecondary : tokens.textSecondary,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 8),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontSize: 13,
                  ),
                ),
                Text(status, style: Theme.of(context).textTheme.bodySmall),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
