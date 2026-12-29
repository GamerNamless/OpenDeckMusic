import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:opendeck_music_source_api/music_source_api.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/audio/equalizer_plugin.dart';
import '../../core/di/database_provider.dart';
import '../../core/di/kernel_provider.dart';
import '../../core/logging/app_logger.dart';
import '../../core/plugins/plugin_catalog.dart';
import '../../core/router/app_router.dart';
import '../../core/system/background_mode.dart';
import '../../core/system/diagnostic_bundle.dart';
import '../../core/system/global_hotkeys_plugin.dart';
import '../../core/theme/app_theme.dart';
import '../../core/update/system_update_plugin.dart';
import '../../core/update/update_checker.dart';
import '../../core/update/update_installer.dart';
import '../../domain/usecases/export_library.dart';
import '../../domain/usecases/import_library.dart';
import '../auth/auth_controller.dart';
import '../player/widgets/equalizer_sheet.dart';
import '../../shared/widgets/smooth_animations.dart';
import 'widgets/appearance_customization_panel.dart';
import 'widgets/appearance_studio_window.dart';
import 'widgets/log_viewer_card.dart';
import 'widgets/settings_chrome.dart';
import 'widgets/storage_and_stats_panel.dart';
import 'widgets/update_dialog.dart';

enum _SettingsSection {
  all,
  appearance,
  sound,
  storage,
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
  bool _includeAppearanceSync = true;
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
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final ctx = _logsSectionKey.currentContext;
        if (mounted && ctx != null) {
          Scrollable.ensureVisible(
            ctx,
            duration: const Duration(milliseconds: 300),
            curve: Curves.easeOutCubic,
          );
        }
      });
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
      if (passphrase == null || passphrase.isEmpty || !mounted) return;
    }

    setState(() {
      _backupBusy = true;
      _backupStatus = null;
    });
    try {
      final kernel = await ref.read(kernelProvider.future);
      final isar = await ref.read(isarServiceProvider.future);
      final exportDir = await getApplicationDocumentsDirectory();

      final settingsPayload = _includeAppearanceSync
          ? <String, dynamic>{
              'appearance': ref.read(appearanceProvider).toJson(),
              'customStyles': ref
                  .read(savedStylesProvider)
                  .where((s) => !s.isBuiltIn)
                  .map((s) => s.toJson())
                  .toList(),
              'pluginVisibility': ref.read(pluginVisibilityProvider).toJson(),
              'equalizer': ref.read(equalizerControllerProvider).toJson(),
            }
          : null;

      final result =
          await ExportLibraryUseCase(
            context: kernel.context,
            isar: isar,
          ).execute(
            outputDirectory: exportDir,
            includeEncryptedTokens: _includeEncryptedTokens,
            passphrase: passphrase,
            settings: settingsPayload,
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
    final result = await showDialog<({String path, String passphrase})?>(
      context: context,
      builder: (_) => const _ImportZipDialog(),
    );

    if (result == null || result.path.isEmpty || !mounted) return;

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

      var stylesMerged = 0;
      var appliedSettings = false;
      final restoredSettings = summary.settings;
      if (restoredSettings != null) {
        final rawAppearance = restoredSettings['appearance'];
        if (rawAppearance is Map<String, dynamic>) {
          ref
              .read(appearanceProvider.notifier)
              .applySettings(AppearanceSettings.fromJson(rawAppearance));
          appliedSettings = true;
        }
        final rawStyles = restoredSettings['customStyles'];
        if (rawStyles is List) {
          final parsed = rawStyles
              .whereType<Map<String, dynamic>>()
              .map(SavedUiStyle.fromJson)
              .toList();
          stylesMerged = ref
              .read(savedStylesProvider.notifier)
              .mergeCustomStyles(parsed);
        }
        final rawVis = restoredSettings['pluginVisibility'];
        if (rawVis is Map<String, dynamic>) {
          ref
              .read(pluginVisibilityProvider.notifier)
              .applyState(PluginVisibilityState.fromJson(rawVis));
          appliedSettings = true;
        }
        final rawEq = restoredSettings['equalizer'];
        if (rawEq is Map<String, dynamic>) {
          await ref
              .read(equalizerControllerProvider.notifier)
              .restoreFromJson(rawEq);
          appliedSettings = true;
        }
      }

      if (mounted) {
        setState(() {
          _backupStatus =
              'Импортировано: ${summary.tracksImported} треков, '
              '${summary.playlistsImported} плейлистов, '
              '${summary.audioFilesRestored} файлов кэша, '
              '${summary.tokensRestored} токенов'
              '${appliedSettings ? ', настройки/оформление восстановлены' : ''}'
              '${stylesMerged > 0 ? ' (+$stylesMerged стилей)' : ''}.';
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
  }) {
    return showDialog<String?>(
      context: context,
      builder: (_) => _PassphraseDialog(title: title, hint: hint),
    );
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
        _activeSection == _SettingsSection.appearance;
    final showSound = _activeSection == _SettingsSection.sound;
    final showStorage = _activeSection == _SettingsSection.storage;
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
              tooltip: 'Скрыть в трей (работа в фоне)',
              onPressed: bgNotifier.hideToTray,
              icon: const Icon(Icons.visibility_off_outlined, size: 20),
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
                SettingsQuickHub(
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
                        SettingsNavPill(
                          key: const Key('settings-tab-all'),
                          label: 'Все',
                          selected: _activeSection == _SettingsSection.all,
                          onTap: () => setState(
                            () => _activeSection = _SettingsSection.all,
                          ),
                        ),
                        SettingsNavPill(
                          key: const Key('settings-tab-appearance'),
                          icon: Icons.palette_outlined,
                          label: 'Внешний вид',
                          selected:
                              _activeSection == _SettingsSection.appearance,
                          onTap: () => setState(
                            () => _activeSection = _SettingsSection.appearance,
                          ),
                        ),
                        SettingsNavPill(
                          key: const Key('settings-tab-sound'),
                          icon: Icons.graphic_eq_rounded,
                          label: 'Звук',
                          selected: _activeSection == _SettingsSection.sound,
                          onTap: () => setState(
                            () => _activeSection = _SettingsSection.sound,
                          ),
                        ),
                        SettingsNavPill(
                          key: const Key('settings-tab-storage'),
                          icon: Icons.cleaning_services_outlined,
                          label: 'Хранилище',
                          selected: _activeSection == _SettingsSection.storage,
                          onTap: () => setState(
                            () => _activeSection = _SettingsSection.storage,
                          ),
                        ),
                        SettingsNavPill(
                          key: const Key('settings-tab-background'),
                          icon: Icons.layers_outlined,
                          label: 'Фон и трей',
                          selected:
                              _activeSection == _SettingsSection.background,
                          onTap: () => setState(
                            () => _activeSection = _SettingsSection.background,
                          ),
                        ),
                        SettingsNavPill(
                          key: const Key('settings-tab-general'),
                          icon: Icons.link_rounded,
                          label: 'Сервисы',
                          selected: _activeSection == _SettingsSection.general,
                          onTap: () => setState(
                            () => _activeSection = _SettingsSection.general,
                          ),
                        ),
                        SettingsNavPill(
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
                        SettingsNavPill(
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
                        const SettingsGroupHeader(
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
                                      SettingsServiceBadge(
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
                        const SettingsGroupHeader(
                          icon: Icons.palette_outlined,
                          title: 'Внешний вид и кастомизация',
                          subtitle: 'Стили, палитра цветов, карточки и компоновка',
                        ),
                        const SizedBox(height: 10),
                        const AppearanceCustomizationPanel(),
                      ],

                      if (showSound) ...[
                        if (showServices || showAppearance)
                          const SizedBox(height: 20),
                        const SettingsGroupHeader(
                          icon: Icons.graphic_eq_rounded,
                          title: 'Звук и сеть',
                          subtitle: '10-полосный эквалайзер, ReplayGain, прокси и экономия трафика',
                        ),
                        const SizedBox(height: 10),
                        const EqualizerPanel(),
                        const SizedBox(height: 12),
                        const NetworkPolicyCard(),
                      ],

                      if (showStorage) ...[
                        if (showServices || showAppearance || showSound)
                          const SizedBox(height: 20),
                        const SettingsGroupHeader(
                          icon: Icons.cleaning_services_outlined,
                          title: 'Хранилище, бэкапы и статистика',
                          subtitle: 'Безопасная очистка кэша без удаления треков, автоснимки и история',
                        ),
                        const SizedBox(height: 10),
                        const CacheManagerCard(),
                        const SizedBox(height: 12),
                        const BackupSchedulerCard(),
                        const SizedBox(height: 12),
                        const ListeningStatsCard(),
                      ],

                      // 2.5 Background Playback & Windows System Tray
                      if (showBackground) ...[
                        const SizedBox(height: 20),
                        const SettingsGroupHeader(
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
                        if (Platform.isWindows) ...[
                          const SizedBox(height: 12),
                          Card(
                            key: const Key('settings-hotkeys-card'),
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
                              child: Builder(
                                builder: (context) {
                                  final hotkeyPlugin = kernelAsync.value?.plugins
                                      .where(
                                        (p) =>
                                            p.id == GlobalHotkeysPlugin.pluginId,
                                      )
                                      .firstOrNull;
                                  final hotkeysActive =
                                      (hotkeyPlugin?.isMounted ?? false) &&
                                      ((hotkeyPlugin?.config['enabled']
                                              as bool?) ??
                                          true);
                                  return Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      SwitchListTile(
                                        key: const Key(
                                          'settings-global-hotkeys-switch',
                                        ),
                                        contentPadding: EdgeInsets.zero,
                                        title: const Text(
                                          'Глобальные горячие клавиши',
                                        ),
                                        subtitle: const Text(
                                          'Управление плеером даже из свёрнутого в трей состояния',
                                        ),
                                        value: hotkeysActive,
                                        onChanged: (enabled) async {
                                          final kernel = ref.read(
                                            kernelProvider.notifier,
                                          );
                                          if (enabled &&
                                              !(hotkeyPlugin?.isMounted ??
                                                  false)) {
                                            await kernel.setPluginEnabled(
                                              GlobalHotkeysPlugin.pluginId,
                                              enabled: true,
                                            );
                                          }
                                          await kernel.updatePluginConfig(
                                            GlobalHotkeysPlugin.pluginId,
                                            {'enabled': enabled},
                                          );
                                        },
                                      ),
                                      const Divider(height: 16),
                                      for (final item
                                          in HotkeyLegendItem.defaults)
                                        Padding(
                                          padding: const EdgeInsets.symmetric(
                                            vertical: 3,
                                          ),
                                          child: Wrap(
                                            spacing: 10,
                                            runSpacing: 4,
                                            crossAxisAlignment:
                                                WrapCrossAlignment.center,
                                            children: [
                                              Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                      horizontal: 8,
                                                      vertical: 3,
                                                    ),
                                                decoration: BoxDecoration(
                                                  color: tokens.surfaceElevated,
                                                  borderRadius:
                                                      BorderRadius.circular(7),
                                                  border: Border.all(
                                                    color: tokens.borderSubtle,
                                                  ),
                                                ),
                                                child: Text(
                                                  item.combo,
                                                  softWrap: true,
                                                  style: Theme.of(context)
                                                      .textTheme
                                                      .labelSmall
                                                      ?.copyWith(
                                                        fontFamily: 'monospace',
                                                      ),
                                                ),
                                              ),
                                              Text(
                                                item.description,
                                                style: Theme.of(
                                                  context,
                                                ).textTheme.bodySmall,
                                              ),
                                            ],
                                          ),
                                        ),
                                    ],
                                  );
                                },
                              ),
                            ),
                          ),
                        ],
                      ],

                      // 3. Navigation visibility. Plugin lifecycle/autostart/config live
                      // on the dedicated Plugins page.
                      if (showPluginsSection) ...[
                        const SizedBox(height: 20),
                        const SettingsGroupHeader(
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
                        SettingsGroupHeader(
                          key: _logsSectionKey,
                          icon: Icons.terminal_rounded,
                          title: 'Диагностика и логи',
                          subtitle: 'Журнал работы ядра, источников и аудиодвижка',
                        ),
                        const SizedBox(height: 10),
                        const LogViewerCard(),
                        const SizedBox(height: 8),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: OutlinedButton.icon(
                            key: const Key('settings-export-diagnostics-btn'),
                            onPressed: () async {
                              try {
                                final file = await exportDiagnosticBundle(
                                  logs: logs,
                                  kernel: kernelAsync.value,
                                );
                                if (context.mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: Text(
                                        'Диагностический архив сохранён: ${file.path}',
                                      ),
                                    ),
                                  );
                                }
                              } catch (e) {
                                if (context.mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(content: Text('Ошибка: $e')),
                                  );
                                }
                              }
                            },
                            icon: const Icon(Icons.bug_report_outlined, size: 16),
                            label: const Text('Собрать диагностический ZIP (без токенов)'),
                          ),
                        ),

                        // 5. Library Backup (ZIP)
                        const SizedBox(height: 20),
                        const SettingsGroupHeader(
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
                                    'backup-include-appearance-checkbox',
                                  ),
                                  contentPadding: EdgeInsets.zero,
                                  value: _includeAppearanceSync,
                                  onChanged: _backupBusy
                                      ? null
                                      : (val) {
                                          setState(
                                            () => _includeAppearanceSync =
                                                val ?? true,
                                          );
                                        },
                                  title: const Text(
                                    'Включить оформление и пользовательские стили',
                                  ),
                                  subtitle: const Text(
                                    'Переносит палитру, скругления, раскладку и сохранённые стили',
                                  ),
                                ),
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
                        const SettingsGroupHeader(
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

class _ImportZipDialog extends StatefulWidget {
  const _ImportZipDialog();

  @override
  State<_ImportZipDialog> createState() => _ImportZipDialogState();
}

class _ImportZipDialogState extends State<_ImportZipDialog> {
  final TextEditingController _pathCtrl = TextEditingController();
  final TextEditingController _passCtrl = TextEditingController();

  @override
  void dispose() {
    _pathCtrl.dispose();
    _passCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Импорт библиотеки из ZIP'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _pathCtrl,
            decoration: const InputDecoration(
              labelText: 'Путь к music_backup_*.zip',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _passCtrl,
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
          onPressed: () => Navigator.of(context).pop(null),
          child: const Text('Отмена'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop((
            path: _pathCtrl.text.trim(),
            passphrase: _passCtrl.text,
          )),
          child: const Text('Импортировать'),
        ),
      ],
    );
  }
}

class _PassphraseDialog extends StatefulWidget {
  const _PassphraseDialog({required this.title, required this.hint});

  final String title;
  final String hint;

  @override
  State<_PassphraseDialog> createState() => _PassphraseDialogState();
}

class _PassphraseDialogState extends State<_PassphraseDialog> {
  final TextEditingController _ctrl = TextEditingController();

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
        obscureText: true,
        decoration: InputDecoration(
          labelText: widget.hint,
          border: const OutlineInputBorder(),
        ),
        onSubmitted: (v) => Navigator.of(context).pop(v),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(null),
          child: const Text('Отмена'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_ctrl.text),
          child: const Text('Продолжить'),
        ),
      ],
    );
  }
}
