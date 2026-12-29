import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:opendeck_music_source_api/music_source_api.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/di/database_provider.dart';
import '../../core/di/kernel_provider.dart';
import '../../core/logging/app_logger.dart';
import '../../core/plugins/plugin_catalog.dart';
import '../../core/router/app_router.dart';
import '../../core/system/background_mode.dart';
import '../../core/theme/app_theme.dart';
import '../../core/update/system_update_plugin.dart';
import '../../core/update/update_checker.dart';
import '../../core/update/update_installer.dart';
import '../../domain/usecases/export_library.dart';
import '../../domain/usecases/import_library.dart';
import '../auth/auth_controller.dart';
import '../../shared/widgets/smooth_animations.dart';
import 'widgets/appearance_customization_panel.dart';
import 'widgets/appearance_studio_window.dart';
import 'widgets/log_viewer_card.dart';
import 'widgets/update_dialog.dart';

enum _SettingsSection {
  all,
  appearance,
  background,
  general,
  visibilityAndPlugins,
  diagnostics,
}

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
    final res = await ref.read(systemUpdateControllerProvider.notifier).checkNow();
    if (res == null && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Системный модуль обновлений отключён. Включите его на вкладке «Плагины».',
          ),
        ),
      );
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

      final result =
          await ExportLibraryUseCase(
            context: kernel.context,
            isar: isar,
          ).execute(
            outputDirectory: exportDir,
            includeEncryptedTokens: _includeEncryptedTokens,
            passphrase: passphrase,
            shareFile: true,
          );

      ref
          .read(appLogHubProvider)
          .info(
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
      ref
          .read(appLogHubProvider)
          .error(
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

      final summary =
          await ImportLibraryUseCase(
            context: kernel.context,
            isar: isar,
          ).execute(
            zipFile: File(result.path),
            targetCacheDirectory: cacheDir,
            passphrase: result.passphrase.isEmpty ? null : result.passphrase,
          );

      ref
          .read(appLogHubProvider)
          .info(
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
      ref
          .read(appLogHubProvider)
          .error(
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
    final kernelAsync = ref.watch(kernelProvider);
    final authAsync = ref.watch(authControllerProvider);
    final visibility = ref.watch(pluginVisibilityProvider);
    final visibilityNotifier = ref.read(pluginVisibilityProvider.notifier);
    final bgSettings = ref.watch(backgroundModeProvider);
    final bgNotifier = ref.read(backgroundModeProvider.notifier);
    final updateState = ref.watch(systemUpdateControllerProvider);
    final updateModuleMounted =
        kernelAsync.value?.mountedPluginIds.contains(
          SystemUpdatePlugin.pluginId,
        ) ??
        false;
    final logs = ref.watch(appLogsProvider);
    final errorCount = logs.where((e) => e.level == AppLogLevel.error).length;
    final tokens = context.tokens;
    final connectedCount =
        authAsync.value?.where((s) => s.isConnected).length ?? 0;
    final totalServices = authAsync.value?.length ?? 4;

    final showServices =
        _activeSection == _SettingsSection.all ||
        _activeSection == _SettingsSection.general;
    final showAppearance =
        _activeSection == _SettingsSection.all ||
        _activeSection == _SettingsSection.appearance ||
        _activeSection == _SettingsSection.general;
    final showBackground =
        _activeSection == _SettingsSection.all ||
        _activeSection == _SettingsSection.background;
    final showPluginsSection =
        _activeSection == _SettingsSection.all ||
        _activeSection == _SettingsSection.visibilityAndPlugins;
    final showDiagnostics =
        _activeSection == _SettingsSection.all ||
        _activeSection == _SettingsSection.diagnostics;

    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        title: const Text('Настройки'),
        actions: [
          IconButton(
            key: const Key('settings-open-studio-appbar-btn'),
            tooltip: 'Открыть редактор внешнего вида',
            onPressed: () => openAppearanceStudioWindow(context),
            icon: Icon(
              Icons.auto_fix_high_rounded,
              size: 20,
              color: tokens.accent,
            ),
          ),
          if (Platform.isWindows)
            IconButton(
              key: const Key('settings-hide-to-tray-btn'),
              tooltip: 'Свернуть в трей (работа в фоне)',
              onPressed: bgNotifier.hideToTray,
              icon: const Icon(Icons.minimize_rounded, size: 20),
            ),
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
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 900),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Quick-Hub overview cards (Samsung One UI / Apple Settings style)
                _SettingsQuickHub(
                  connectedCount: connectedCount,
                  totalServices: totalServices,
                  updateState: updateState,
                  updateModuleMounted: updateModuleMounted,
                  errorCount: errorCount,
                  onTapServices: () =>
                      setState(() => _activeSection = _SettingsSection.general),
                  onTapAppearance: () => openAppearanceStudioWindow(context),
                  onTapUpdates: !updateModuleMounted
                      ? () => setState(
                          () => _activeSection = _SettingsSection.diagnostics,
                        )
                      : updateState.hasUpdate
                      ? () => showInAppUpdateDialog(context, ref)
                      : _handleCheckUpdates,
                  onTapLogs: () => setState(
                    () => _activeSection = _SettingsSection.diagnostics,
                  ),
                ),
                const SizedBox(height: 12),
                // Clean single-row pill navigation bar for Settings sections
                FrostedGlassBox(
                  borderRadius: 999,
                  padding: const EdgeInsets.all(4),
                  child: SizedBox(
                    height: 38,
                    child: ListView(
                      key: const Key('settings-section-tabs'),
                      scrollDirection: Axis.horizontal,
                      children: [
                        _SettingsNavPill(
                          key: const Key('settings-tab-all'),
                          label: 'Все',
                          selected: _activeSection == _SettingsSection.all,
                          onTap: () => setState(
                            () => _activeSection = _SettingsSection.all,
                          ),
                        ),
                        _SettingsNavPill(
                          key: const Key('settings-tab-appearance'),
                          icon: Icons.palette_outlined,
                          label: 'Внешний вид',
                          selected:
                              _activeSection == _SettingsSection.appearance,
                          onTap: () => setState(
                            () => _activeSection = _SettingsSection.appearance,
                          ),
                        ),
                        _SettingsNavPill(
                          key: const Key('settings-tab-background'),
                          icon: Icons.layers_outlined,
                          label: 'Фон и трей',
                          selected:
                              _activeSection == _SettingsSection.background,
                          onTap: () => setState(
                            () => _activeSection = _SettingsSection.background,
                          ),
                        ),
                        _SettingsNavPill(
                          key: const Key('settings-tab-general'),
                          icon: Icons.link_rounded,
                          label: 'Сервисы',
                          selected: _activeSection == _SettingsSection.general,
                          onTap: () => setState(
                            () => _activeSection = _SettingsSection.general,
                          ),
                        ),
                        _SettingsNavPill(
                          key: const Key('settings-tab-plugins'),
                          icon: Icons.visibility_outlined,
                          label: 'Вкладки',
                          selected:
                              _activeSection ==
                              _SettingsSection.visibilityAndPlugins,
                          onTap: () => setState(
                            () => _activeSection =
                                _SettingsSection.visibilityAndPlugins,
                          ),
                        ),
                        _SettingsNavPill(
                          key: const Key('settings-tab-diagnostics'),
                          icon: Icons.system_update_rounded,
                          label: errorCount > 0
                              ? 'Система и логи ($errorCount)'
                              : 'Система и логи',
                          selected:
                              _activeSection == _SettingsSection.diagnostics,
                          onTap: () => setState(
                            () => _activeSection = _SettingsSection.diagnostics,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                SmoothEntrance(
                  key: ValueKey<_SettingsSection>(_activeSection),
                  duration: const Duration(milliseconds: 190),
                  slideY: 5.0,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (showServices) ...[
                        // 1. Streaming Services & Per-Source Ad Filters
                        const _SettingsGroupHeader(
                          icon: Icons.link_rounded,
                          title: 'Музыкальные сервисы',
                          subtitle: 'Аккаунты, рекомендации и фильтрация рекламы',
                        ),
                        const SizedBox(height: 10),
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
                                  Icon(
                                    Icons.waves_rounded,
                                    color: tokens.accent,
                                    size: 24,
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Text(
                                      'Единый поток рекомендаций',
                                      style: Theme.of(context)
                                          .textTheme
                                          .titleLarge,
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
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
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
                                        onTap: () =>
                                            context.push(AppRoutes.auth),
                                      ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (kernelAsync.value != null &&
                            kernelAsync
                                .value!
                                .sourceAdFilterStates
                                .isNotEmpty) ...[
                          const SizedBox(height: 12),
                          Card(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Padding(
                                    padding: const EdgeInsets.fromLTRB(
                                      16,
                                      8,
                                      16,
                                      4,
                                    ),
                                    child: Text(
                                      'Фильтр рекламы в рекомендациях',
                                      style: Theme.of(context)
                                          .textTheme
                                          .titleMedium,
                                    ),
                                  ),
                                  for (final entry
                                      in kernelAsync
                                          .value!
                                          .sourceAdFilterStates
                                          .entries)
                                    Builder(
                                      builder: (context) {
                                        final source = kernelAsync
                                            .value!
                                            .context
                                            .tryGet<MusicSource>(entry.key);
                                        final label =
                                            source?.displayName ?? entry.key;
                                        return SwitchListTile(
                                          key: Key(
                                            'ad-filter-switch-${entry.key}',
                                          ),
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
                      ],

                      // 2. Full Appearance & Style Customization Studio
                      if (showAppearance) ...[
                        if (showServices) const SizedBox(height: 20),
                        const _SettingsGroupHeader(
                          icon: Icons.palette_outlined,
                          title: 'Внешний вид и кастомизация',
                          subtitle: 'Стили, палитра цветов, карточки и компоновка',
                        ),
                        const SizedBox(height: 10),
                        const AppearanceCustomizationPanel(),
                      ],

                      // 2.5 Background Playback & Windows System Tray
                      if (showBackground) ...[
                        const SizedBox(height: 20),
                        const _SettingsGroupHeader(
                          icon: Icons.layers_outlined,
                          title: 'Фоновый режим и системный трей',
                          subtitle: 'Поведение окна при закрытии и фон воспроизведения',
                        ),
                        const SizedBox(height: 10),
                        Card(
                          key: const Key('settings-background-card'),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                SwitchListTile(
                                  key: const Key('settings-bg-enable-switch'),
                                  title: const Text('Работа в фоновом режиме'),
                                  subtitle: const Text(
                                    'Музыка, очередь и OBS-сервер продолжают работать после закрытия окна',
                                  ),
                                  value: bgSettings.keepRunningInBackground,
                                  onChanged:
                                      bgNotifier.setKeepRunningInBackground,
                                ),
                                SwitchListTile(
                                  key: const Key('settings-bg-tray-switch'),
                                  title: const Text(
                                    'Сворачивать в системный трей по кнопке «×»',
                                  ),
                                  subtitle: const Text(
                                    'Windows: иконка в трее с меню (Открыть / Пауза / След. трек / Выход)',
                                  ),
                                  value: bgSettings.minimizeToTrayOnClose,
                                  onChanged: bgSettings.keepRunningInBackground
                                      ? bgNotifier.setMinimizeToTrayOnClose
                                      : null,
                                ),
                                SwitchListTile(
                                  key: const Key('settings-bg-tooltip-switch'),
                                  title: const Text(
                                    'Показывать текущий трек при наведении на трей',
                                  ),
                                  value: bgSettings.showTrayTrackTooltip,
                                  onChanged: bgSettings.keepRunningInBackground
                                      ? bgNotifier.setShowTrayTrackTooltip
                                      : null,
                                ),
                                if (Platform.isWindows)
                                  Padding(
                                    padding: const EdgeInsets.fromLTRB(
                                      16,
                                      4,
                                      16,
                                      8,
                                    ),
                                    child: Wrap(
                                      spacing: 8,
                                      runSpacing: 8,
                                      children: [
                                        FilledButton.tonalIcon(
                                          onPressed: bgNotifier.hideToTray,
                                          icon: const Icon(
                                            Icons.minimize_rounded,
                                            size: 17,
                                          ),
                                          label: const Text(
                                            'Свернуть в трей сейчас',
                                          ),
                                        ),
                                        OutlinedButton.icon(
                                          onPressed: bgNotifier.quitCompletely,
                                          icon: const Icon(
                                            Icons.power_settings_new_rounded,
                                            size: 16,
                                          ),
                                          label: const Text('Полностью выйти'),
                                        ),
                                      ],
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ],

                      // 3. Navigation visibility. Plugin lifecycle/autostart/config live
                      // on the dedicated Plugins page.
                      if (showPluginsSection) ...[
                        const SizedBox(height: 20),
                        const _SettingsGroupHeader(
                          icon: Icons.visibility_outlined,
                          title: 'Отображение вкладок',
                          subtitle: 'Управление панелью навигации и переходом к плагинам',
                        ),
                        const SizedBox(height: 10),
                        Card(
                          key: const Key('settings-visibility-card'),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                SwitchListTile(
                                  key: const Key('settings-show-plugins-tab'),
                                  title: const Text(
                                    'Показывать вкладку «Плагины» в меню',
                                  ),
                                  subtitle: const Text(
                                    'Отдельная вкладка с плагинами, их автозапуском, настройками и состоянием ядра',
                                  ),
                                  value: visibility.showPluginsTab,
                                  onChanged:
                                      visibilityNotifier.setShowPluginsTab,
                                ),
                                SwitchListTile(
                                  key: const Key('settings-show-streamer-tab'),
                                  title: const Text(
                                    'Показывать вкладку «Стример» в меню',
                                  ),
                                  subtitle: const Text(
                                    'Студия OBS-алерта и предпросмотр оверлея для прямых эфиров',
                                  ),
                                  value: visibility.showStreamerTab,
                                  onChanged:
                                      visibilityNotifier.setShowStreamerTab,
                                ),
                                Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                    16,
                                    4,
                                    16,
                                    10,
                                  ),
                                  child: Wrap(
                                    spacing: 10,
                                    runSpacing: 8,
                                    children: [
                                      FilledButton.tonalIcon(
                                        key: const Key(
                                          'settings-open-plugins-page',
                                        ),
                                        onPressed: () =>
                                            context.go(AppRoutes.plugins),
                                        icon: const Icon(
                                          Icons.extension_rounded,
                                          size: 18,
                                        ),
                                        label: const Text(
                                          'Открыть вкладку «Плагины»',
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],

                      // 4. Event & Error Logs + Backup + Updates
                      if (showDiagnostics) ...[
                        const SizedBox(height: 20),
                        _SettingsGroupHeader(
                          key: _logsSectionKey,
                          icon: Icons.terminal_rounded,
                          title: 'Диагностика и логи',
                          subtitle: 'Журнал работы ядра, источников и аудиодвижка',
                        ),
                        const SizedBox(height: 10),
                        const LogViewerCard(),

                        // 5. Library Backup (ZIP)
                        const SizedBox(height: 20),
                        const _SettingsGroupHeader(
                          icon: Icons.archive_outlined,
                          title: 'Перенос библиотеки (ZIP)',
                          subtitle: 'Резервная копия треков, плейлистов, лайков и кэша',
                        ),
                        const SizedBox(height: 10),
                        Card(
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Кроссплатформенный бэкап (JSON + кэш)',
                                  style: Theme.of(context)
                                      .textTheme
                                      .titleMedium,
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
                                  key: const Key(
                                    'backup-include-tokens-checkbox',
                                  ),
                                  contentPadding: EdgeInsets.zero,
                                  value: _includeEncryptedTokens,
                                  onChanged: _backupBusy
                                      ? null
                                      : (val) {
                                          setState(
                                            () => _includeEncryptedTokens =
                                                val ?? false,
                                          );
                                        },
                                  title: const Text(
                                    'Включить токены авторизации (шифрованно)',
                                  ),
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
                                      onPressed: _backupBusy
                                          ? null
                                          : _handleExport,
                                      icon: const Icon(Icons.archive_outlined),
                                      label: const Text('Экспорт ZIP'),
                                    ),
                                    OutlinedButton.icon(
                                      key: const Key('backup-import-btn'),
                                      onPressed: _backupBusy
                                          ? null
                                          : _handleImport,
                                      icon: const Icon(
                                        Icons.unarchive_outlined,
                                      ),
                                      label: const Text('Импорт ZIP'),
                                    ),
                                  ],
                                ),
                                if (_backupStatus != null) ...[
                                  const SizedBox(height: 12),
                                  Text(
                                    _backupStatus!,
                                    style: Theme.of(context)
                                        .textTheme
                                        .bodySmall,
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),

                        // 6. Updates (driven by system:update_checker kernel module)
                        const SizedBox(height: 20),
                        const _SettingsGroupHeader(
                          icon: Icons.system_update_rounded,
                          title: 'Системные обновления',
                          subtitle: 'Модуль проверки новых версий на GitHub Releases',
                        ),
                        const SizedBox(height: 10),
                        Card(
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Icon(
                                      Icons.system_update_rounded,
                                      color: tokens.accent,
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            'Версия ${UpdateChecker.currentAppVersion}',
                                            style: Theme.of(context)
                                                .textTheme
                                                .titleMedium,
                                          ),
                                          Text(
                                            updateModuleMounted
                                                ? 'Системный модуль активен • автопроверка каждые ${updateState.checkIntervalHours} ч'
                                                : 'Системный модуль обновлений остановлен',
                                            style: Theme.of(context)
                                                .textTheme
                                                .bodySmall,
                                          ),
                                        ],
                                      ),
                                    ),
                                    if (updateModuleMounted)
                                      FilledButton.tonal(
                                        key: const Key('settings-check-updates'),
                                        onPressed: updateState.isChecking
                                            ? null
                                            : _handleCheckUpdates,
                                        child: updateState.isChecking
                                            ? const SizedBox(
                                                width: 16,
                                                height: 16,
                                                child:
                                                    CircularProgressIndicator(
                                                      strokeWidth: 2,
                                                    ),
                                              )
                                            : const Text('Проверить'),
                                      )
                                    else
                                      FilledButton.tonal(
                                        onPressed: () => ref
                                            .read(kernelProvider.notifier)
                                            .setPluginEnabled(
                                              SystemUpdatePlugin.pluginId,
                                              enabled: true,
                                            ),
                                        child: const Text('Включить модуль'),
                                      ),
                                  ],
                                ),
                                if (updateState.lastResult != null) ...[
                                  const SizedBox(height: 10),
                                  Text(
                                    updateState.lastResult!.message ?? '',
                                    key: const Key('settings-update-message'),
                                    style: Theme.of(context)
                                        .textTheme
                                        .bodySmall,
                                  ),
                                  if (updateState.lastResult!.status ==
                                      UpdateStatus.updateAvailable) ...[
                                    const SizedBox(height: 10),
                                    if (updateState.installState.isBusy) ...[
                                      ClipRRect(
                                        borderRadius: BorderRadius.circular(999),
                                        child: LinearProgressIndicator(
                                          value:
                                              updateState.installState.stage ==
                                                  UpdateInstallStage.downloading
                                              ? updateState
                                                    .installState
                                                    .fraction
                                              : null,
                                          minHeight: 5,
                                        ),
                                      ),
                                      const SizedBox(height: 8),
                                    ],
                                    FilledButton.icon(
                                      key: const Key('settings-install-update'),
                                      onPressed: () => showInAppUpdateDialog(
                                        context,
                                        ref,
                                        autoStartDownload:
                                            updateState.installState.stage ==
                                                UpdateInstallStage.idle &&
                                            updateState
                                                .lastResult!
                                                .hasDirectBinaryAsset,
                                      ),
                                      icon: const Icon(Icons.download_rounded),
                                      label: Text(
                                        updateState.installState.isBusy
                                            ? 'Показать загрузку ${updateState.lastResult!.latestVersion}'
                                            : 'Скачать и обновить до ${updateState.lastResult!.latestVersion}',
                                      ),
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
        ),
      ),
    );
  }
}

class _SettingsGroupHeader extends StatelessWidget {
  const _SettingsGroupHeader({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
  });

  final IconData icon;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Row(
      children: [
        Container(
          width: 34,
          height: 34,
          decoration: BoxDecoration(
            color: tokens.accent.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(11),
            border: Border.all(color: tokens.accent.withValues(alpha: 0.3)),
          ),
          child: Icon(icon, size: 17, color: tokens.accent),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              Text(
                subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _SettingsNavPill extends StatelessWidget {
  const _SettingsNavPill({
    super.key,
    this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final IconData? icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Padding(
      padding: const EdgeInsets.only(right: 4),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(999),
          onTap: onTap,
          child: AnimatedContainer(
            duration: Duration(
              milliseconds: (160 * tokens.animationScale).round().clamp(0, 320),
            ),
            curve: Curves.easeOutCubic,
            padding: const EdgeInsets.symmetric(horizontal: 13),
            decoration: BoxDecoration(
              color: selected
                  ? tokens.accent.withValues(alpha: 0.20)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: selected
                    ? tokens.accent.withValues(alpha: 0.5)
                    : Colors.transparent,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (icon != null) ...[
                  Icon(
                    icon,
                    size: 15,
                    color: selected ? tokens.accent : tokens.textSecondary,
                  ),
                  const SizedBox(width: 6),
                ],
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    color: selected ? tokens.textPrimary : tokens.textSecondary,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SettingsQuickHub extends StatelessWidget {
  const _SettingsQuickHub({
    required this.connectedCount,
    required this.totalServices,
    required this.updateState,
    required this.updateModuleMounted,
    required this.errorCount,
    required this.onTapServices,
    required this.onTapAppearance,
    required this.onTapUpdates,
    required this.onTapLogs,
  });

  final int connectedCount;
  final int totalServices;
  final SystemUpdateState updateState;
  final bool updateModuleMounted;
  final int errorCount;
  final VoidCallback onTapServices;
  final VoidCallback onTapAppearance;
  final VoidCallback onTapUpdates;
  final VoidCallback onTapLogs;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final updateSubtitle = !updateModuleMounted
        ? 'Модуль выкл.'
        : updateState.isChecking
        ? 'Проверка…'
        : updateState.hasUpdate
        ? 'Доступна ${updateState.lastResult?.latestVersion}'
        : 'v${UpdateChecker.currentAppVersion}';

    final tiles = [
      (
        icon: Icons.link_rounded,
        title: 'Сервисы',
        subtitle: '$connectedCount / $totalServices активны',
        highlight: connectedCount > 0,
        onTap: onTapServices,
      ),
      (
        icon: Icons.auto_fix_high_rounded,
        title: 'Редактор стиля',
        subtitle: 'Цвета и компоновка',
        highlight: false,
        onTap: onTapAppearance,
      ),
      (
        icon: Icons.system_update_rounded,
        title: 'Обновления',
        subtitle: updateSubtitle,
        highlight: updateState.hasUpdate,
        onTap: onTapUpdates,
      ),
      (
        icon: Icons.terminal_rounded,
        title: 'Диагностика',
        subtitle: errorCount > 0 ? 'Ошибок: $errorCount' : 'Ошибок нет',
        highlight: errorCount > 0,
        onTap: onTapLogs,
      ),
    ];

    return LayoutBuilder(
      builder: (context, constraints) {
        final cols = constraints.maxWidth >= 680 ? 4 : 2;
        final spacing = 8.0;
        final tileWidth =
            (constraints.maxWidth - spacing * (cols - 1)) / cols;
        return Wrap(
          spacing: spacing,
          runSpacing: spacing,
          children: [
            for (final t in tiles)
              SizedBox(
                width: tileWidth,
                child: HoverLiftCard(
                  onTap: t.onTap,
                  borderRadius: tokens.cardRadius,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 32,
                        height: 32,
                        decoration: BoxDecoration(
                          color: t.highlight
                              ? tokens.accent.withValues(alpha: 0.18)
                              : tokens.surfaceElevated,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Icon(
                          t.icon,
                          size: 16,
                          color:
                              t.highlight ? tokens.accent : tokens.textSecondary,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              t.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            Text(
                              t.subtitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodySmall
                                  ?.copyWith(fontSize: 11),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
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
                color: connected
                    ? tokens.accentSecondary
                    : tokens.textSecondary,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 8),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  style: Theme.of(context).textTheme.titleMedium
                      ?.copyWith(fontSize: 13),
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
