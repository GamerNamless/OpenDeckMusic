import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/di/kernel_provider.dart';
import '../../core/plugins/plugin_catalog.dart';
import '../../core/router/app_router.dart';
import '../../core/theme/app_theme.dart';
import '../../shared/widgets/smooth_animations.dart';
import 'plugin_config_dialogs.dart';

enum _PluginScope { main, embedded, hidden }

/// Dedicated "Плагины" tab. Built-in plugins live on their own tab so the main
/// list stays clean; every plugin has runtime power, persisted autostart,
/// configuration, reload, and visibility controls.
class PluginsScreen extends ConsumerStatefulWidget {
  const PluginsScreen({super.key});

  @override
  ConsumerState<PluginsScreen> createState() => _PluginsScreenState();
}

class _PluginsScreenState extends ConsumerState<PluginsScreen> {
  PluginCategory? _selectedCategory;
  String _searchQuery = '';
  _PluginScope _scope = _PluginScope.main;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final kernelAsync = ref.watch(kernelProvider);
    final visibility = ref.watch(pluginVisibilityProvider);
    final visibilityNotifier = ref.read(pluginVisibilityProvider.notifier);

    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        title: const Text('Плагины'),
        actions: [
          IconButton(
            tooltip: 'Видимость вкладок в Настройках',
            onPressed: () => context.go(AppRoutes.settings),
            icon: const Icon(Icons.visibility_outlined),
          ),
        ],
      ),
      body: kernelAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (err, _) => Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text('Ошибка ядра плагинов: $err'),
          ),
        ),
        data: (kernel) {
          final allPlugins = kernel.plugins;
          final hiddenCount = allPlugins
              .where((p) => visibility.isHidden(p.id))
              .length;
          final builtInCount = allPlugins
              .where((p) => PluginCatalog.describe(p.id).isBuiltIn)
              .length;
          final embeddedVisibleCount = allPlugins.where((p) {
            final desc = PluginCatalog.describe(p.id);
            return desc.isBuiltIn && !visibility.isHidden(p.id);
          }).length;
          final mainVisibleCount = allPlugins
              .where(
                (p) =>
                    !PluginCatalog.describe(p.id).isBuiltIn &&
                    !visibility.isHidden(p.id),
              )
              .length;
          final activeCount = allPlugins.where((p) => p.isMounted).length;

          final query = _searchQuery.trim().toLowerCase();
          final filtered = allPlugins.where((plugin) {
            final desc = PluginCatalog.describe(plugin.id);
            final isHidden = visibility.isHidden(plugin.id);
            switch (_scope) {
              case _PluginScope.main:
                if (desc.isBuiltIn || isHidden) return false;
              case _PluginScope.embedded:
                if (!desc.isBuiltIn || isHidden) return false;
              case _PluginScope.hidden:
                if (!isHidden) return false;
            }
            if (_selectedCategory != null &&
                desc.category != _selectedCategory) {
              return false;
            }
            if (query.isNotEmpty) {
              final hay =
                  '${desc.title} ${plugin.id} ${desc.description} ${desc.category.label}'
                      .toLowerCase();
              if (!hay.contains(query)) return false;
            }
            return true;
          }).toList();

          final emptyMessage = switch (_scope) {
            _PluginScope.main => (
              icon: Icons.extension_outlined,
              title: 'Основные плагины не установлены',
              subtitle:
                  'Встроенные плагины работают из отдельной вкладки. '
                  'Основной список предназначен для дополнительных плагинов.',
              actionLabel: 'Открыть встроенные',
              onAction: () => setState(() => _scope = _PluginScope.embedded),
            ),
            _PluginScope.embedded => (
              icon: Icons.extension_rounded,
              title: 'Встроенные плагины не найдены',
              subtitle:
                  'Измените запрос или категорию. Скрытые плагины доступны '
                  'на вкладке «Скрытые».',
              actionLabel: hiddenCount > 0 ? 'Показать скрытые' : null,
              onAction: hiddenCount > 0
                  ? () => setState(() => _scope = _PluginScope.hidden)
                  : null,
            ),
            _PluginScope.hidden => (
              icon: Icons.visibility_off_outlined,
              title: 'Скрытых плагинов нет',
              subtitle:
                  'Скрытие не отключает плагин — он продолжает работать. '
                  'Вернуть плагин можно кнопкой глаза в его карточке.',
              actionLabel: null,
              onAction: null,
            ),
          };

          return SingleChildScrollView(
            key: const Key('plugins-list-view'),
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _PluginsScopeBar(
                  scope: _scope,
                  onScopeChanged: (scope) => setState(() => _scope = scope),
                  mainCount: mainVisibleCount,
                  embeddedCount: embeddedVisibleCount,
                  hiddenCount: hiddenCount,
                ),
                const SizedBox(height: 10),
                _KernelSummaryCard(kernel: kernel, visibility: visibility),
                const SizedBox(height: 10),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Row(
                      children: [
                        Container(
                          width: 36,
                          height: 36,
                          decoration: BoxDecoration(
                            color: tokens.accent.withValues(alpha: 0.16),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Icon(
                            Icons.extension_rounded,
                            color: tokens.accent,
                            size: 20,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Встроенные плагины OpenDeck Music',
                                style: Theme.of(context).textTheme.titleMedium,
                              ),
                              const SizedBox(height: 2),
                              Text(
                                'Вшито: $builtInCount • Активно: $activeCount • '
                                'Автозапуск: ${kernel.autostartCount} • '
                                'Скрыто: $hiddenCount',
                                key: const Key('plugins-summary-text'),
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  key: const Key('plugins-search-field'),
                  onChanged: (v) => setState(() => _searchQuery = v),
                  decoration: const InputDecoration(
                    hintText: 'Поиск плагина по названию, ID или описанию…',
                    prefixIcon: Icon(Icons.search_rounded, size: 19),
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    ChoiceChip(
                      key: const Key('plugins-cat-all'),
                      label: const Text('Все категории'),
                      selected: _selectedCategory == null,
                      onSelected: (_) =>
                          setState(() => _selectedCategory = null),
                    ),
                    for (final cat in PluginCategory.values)
                      ChoiceChip(
                        key: Key('plugins-cat-${cat.name}'),
                        label: Text(cat.label),
                        selected: _selectedCategory == cat,
                        onSelected: (_) =>
                            setState(() => _selectedCategory = cat),
                      ),
                  ],
                ),
                if (_scope == _PluginScope.embedded) ...[
                  const SizedBox(height: 8),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: FilterChip(
                      key: const Key('plugins-hide-debug-toggle'),
                      avatar: const Icon(Icons.bug_report_outlined, size: 16),
                      label: const Text('Скрывать служебные dev:*'),
                      selected: visibility.hideDebugPlugins,
                      onSelected: visibilityNotifier.setHideDebugPlugins,
                    ),
                  ),
                ],
                if (_scope == _PluginScope.hidden &&
                    (visibility.hiddenPluginIds.isNotEmpty ||
                        visibility.hideDebugPlugins)) ...[
                  const SizedBox(height: 8),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: OutlinedButton.icon(
                      key: const Key('plugins-unhide-all'),
                      onPressed: visibilityNotifier.unhideAll,
                      icon: const Icon(Icons.restore_rounded, size: 17),
                      label: const Text('Вернуть все скрытые'),
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                if (filtered.isEmpty)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        children: [
                          Icon(
                            emptyMessage.icon,
                            size: 38,
                            color: tokens.textSecondary,
                          ),
                          const SizedBox(height: 10),
                          Text(
                            emptyMessage.title,
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          const SizedBox(height: 6),
                          Text(
                            emptyMessage.subtitle,
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                          if (emptyMessage.actionLabel != null &&
                              emptyMessage.onAction != null) ...[
                            const SizedBox(height: 12),
                            FilledButton.tonal(
                              onPressed: emptyMessage.onAction,
                              child: Text(emptyMessage.actionLabel!),
                            ),
                          ],
                        ],
                      ),
                    ),
                  )
                else
                  for (final plugin in filtered) ...[
                    _PluginDetailCard(
                      plugin: plugin,
                      descriptor: PluginCatalog.describe(plugin.id),
                      isHidden: visibility.isHidden(plugin.id),
                      onToggleEnabled: plugin.isRegistered
                          ? (enabled) => ref
                                .read(kernelProvider.notifier)
                                .setPluginEnabled(plugin.id, enabled: enabled)
                          : null,
                      onToggleAutostart: plugin.isRegistered
                          ? (enabled) => ref
                                .read(kernelProvider.notifier)
                                .setPluginAutostart(plugin.id, enabled: enabled)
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
                          ? () => openPluginConfigDialog(context, ref, plugin)
                          : null,
                    ),
                    const SizedBox(height: 10),
                  ],
              ],
            ),
          );
        },
      ),
    );
  }
}

class _PluginsScopeBar extends StatelessWidget {
  const _PluginsScopeBar({
    required this.scope,
    required this.onScopeChanged,
    required this.mainCount,
    required this.embeddedCount,
    required this.hiddenCount,
  });

  final _PluginScope scope;
  final ValueChanged<_PluginScope> onScopeChanged;
  final int mainCount;
  final int embeddedCount;
  final int hiddenCount;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: tokens.surfaceGlass,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: tokens.borderSubtle.withValues(alpha: tokens.borderOpacity),
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: _ScopeButton(
              key: const Key('plugins-scope-main'),
              icon: Icons.widgets_outlined,
              label: 'Основные',
              count: mainCount,
              selected: scope == _PluginScope.main,
              onTap: () => onScopeChanged(_PluginScope.main),
            ),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: _ScopeButton(
              key: const Key('plugins-toggle-builtin'),
              icon: Icons.extension_rounded,
              label: 'Встроенные',
              count: embeddedCount,
              selected: scope == _PluginScope.embedded,
              onTap: () => onScopeChanged(_PluginScope.embedded),
            ),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: _ScopeButton(
              key: const Key('plugins-toggle-hidden'),
              icon: Icons.visibility_off_outlined,
              label: 'Скрытые',
              count: hiddenCount,
              selected: scope == _PluginScope.hidden,
              onTap: () => onScopeChanged(_PluginScope.hidden),
            ),
          ),
        ],
      ),
    );
  }
}

class _ScopeButton extends StatelessWidget {
  const _ScopeButton({
    super.key,
    required this.icon,
    required this.label,
    required this.count,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final int count;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          height: 38,
          padding: const EdgeInsets.symmetric(horizontal: 6),
          decoration: BoxDecoration(
            color: selected
                ? tokens.accent.withValues(alpha: 0.18)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: selected
                  ? tokens.accent.withValues(alpha: 0.42)
                  : Colors.transparent,
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                size: 15,
                color: selected ? tokens.accent : tokens.textSecondary,
              ),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    color: selected ? tokens.textPrimary : tokens.textSecondary,
                  ),
                ),
              ),
              const SizedBox(width: 4),
              Text(
                '$count',
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  color: selected ? tokens.accent : tokens.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _KernelSummaryCard extends ConsumerWidget {
  const _KernelSummaryCard({required this.kernel, required this.visibility});

  final KernelRuntimeState kernel;
  final PluginVisibilityState visibility;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = context.tokens;
    return Card(
      key: const Key('plugins-kernel-card'),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 12, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.hub_rounded, size: 18, color: tokens.accent),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Ядро и управление плагинами',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                Chip(
                  visualDensity: VisualDensity.compact,
                  label: Text('Профиль: ${kernel.profile.name}'),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              '${kernel.mountedPluginIds.length}/${kernel.plugins.length} активно • '
              '${kernel.providedServices.length} сервисов • '
              '${kernel.autostartCount} в автозапуске',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            if (!visibility.hideDebugPlugins) ...[
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.fromLTRB(10, 6, 4, 6),
                decoration: BoxDecoration(
                  color: tokens.surfaceElevated.withValues(alpha: 0.55),
                  borderRadius: BorderRadius.circular(11),
                  border: Border.all(
                    color: tokens.borderSubtle.withValues(alpha: 0.65),
                  ),
                ),
                child: Row(
                  children: [
                    Icon(
                      kernel.isStubMounted
                          ? Icons.check_circle_outline_rounded
                          : Icons.power_settings_new_rounded,
                      size: 16,
                      color: kernel.isStubMounted
                          ? tokens.accentSecondary
                          : tokens.textSecondary,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        kernel.stubProbeLabel != null
                            ? 'Сервис stub:probe активен (${kernel.stubProbeLabel})'
                            : 'Сервис stub:probe демонтирован (ресурсы освобождены)',
                        key: const Key('kernel-stub-status'),
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                    TextButton(
                      key: const Key('kernel-stub-toggle'),
                      onPressed: () =>
                          ref.read(kernelProvider.notifier).toggleStubPlugin(),
                      child: Text(
                        kernel.isStubMounted ? 'Демонтировать' : 'Смонтировать',
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _PluginDetailCard extends StatelessWidget {
  const _PluginDetailCard({
    required this.plugin,
    required this.descriptor,
    required this.isHidden,
    required this.onToggleEnabled,
    required this.onToggleAutostart,
    required this.onToggleHidden,
    required this.onReload,
    required this.onConfigure,
  });

  final ManagedPluginInfo plugin;
  final PluginDescriptor descriptor;
  final bool isHidden;
  final ValueChanged<bool>? onToggleEnabled;
  final ValueChanged<bool>? onToggleAutostart;
  final VoidCallback onToggleHidden;
  final VoidCallback? onReload;
  final VoidCallback? onConfigure;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final statusColor = plugin.isMounted
        ? tokens.accentSecondary
        : tokens.textSecondary;

    return AnimatedOpacity(
      duration: const Duration(milliseconds: 200),
      opacity: isHidden ? 0.6 : 1.0,
      child: HoverLiftCard(
        key: Key('plugin-card-${plugin.id}'),
        borderRadius: 12,
        hoverScale: 1.004,
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AnimatedContainer(
                  duration: const Duration(milliseconds: 220),
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: statusColor.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: Icon(descriptor.icon, color: statusColor, size: 19),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        descriptor.title,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 1),
                      Text(
                        plugin.version != null
                            ? '${plugin.id} • v${plugin.version}'
                            : plugin.id,
                        style: Theme.of(context).textTheme.bodySmall
                            ?.copyWith(fontFamily: 'Consolas', fontSize: 10.5),
                      ),
                    ],
                  ),
                ),
                Switch(
                  key: Key('plugins-page-switch-${plugin.id}'),
                  value: plugin.isMounted,
                  onChanged: onToggleEnabled,
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              descriptor.description,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: tokens.textPrimary.withValues(alpha: 0.85),
                height: 1.35,
              ),
            ),
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.fromLTRB(10, 4, 4, 4),
              decoration: BoxDecoration(
                color: tokens.surfaceElevated.withValues(alpha: 0.55),
                borderRadius: BorderRadius.circular(11),
                border: Border.all(
                  color: tokens.borderSubtle.withValues(alpha: 0.65),
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.rocket_launch_outlined,
                    size: 16,
                    color: plugin.autostart
                        ? tokens.accentSecondary
                        : tokens.textSecondary,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Автозапуск с приложением',
                          style: Theme.of(context).textTheme.titleSmall
                              ?.copyWith(fontSize: 12),
                        ),
                        Text(
                          plugin.autostart
                              ? 'Будет запущен при следующем старте'
                              : 'Запускается только вручную',
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(fontSize: 10.5),
                        ),
                      ],
                    ),
                  ),
                  Switch(
                    key: Key('plugins-autostart-${plugin.id}'),
                    value: plugin.autostart,
                    onChanged: onToggleAutostart,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: Wrap(
                    spacing: 5,
                    runSpacing: 5,
                    children: [
                      Chip(
                        visualDensity: VisualDensity.compact,
                        label: Text(descriptor.category.label),
                      ),
                      if (descriptor.isBuiltIn)
                        const Chip(
                          visualDensity: VisualDensity.compact,
                          label: Text('Встроенный'),
                        ),
                      if (descriptor.isCore)
                        const Chip(
                          visualDensity: VisualDensity.compact,
                          label: Text('Ядро'),
                        ),
                      if (descriptor.isDebug)
                        const Chip(
                          visualDensity: VisualDensity.compact,
                          label: Text('Отладка'),
                        ),
                      if (plugin.autostart)
                        Chip(
                          visualDensity: VisualDensity.compact,
                          avatar: Icon(
                            Icons.bolt_rounded,
                            size: 13,
                            color: tokens.accentSecondary,
                          ),
                          label: const Text('Автозапуск'),
                        ),
                      if (isHidden)
                        Chip(
                          visualDensity: VisualDensity.compact,
                          avatar: const Icon(
                            Icons.visibility_off_outlined,
                            size: 13,
                          ),
                          label: const Text('Скрыт'),
                        ),
                    ],
                  ),
                ),
                IconButton(
                  key: Key('plugins-hide-${plugin.id}'),
                  tooltip: isHidden
                      ? 'Показать плагин в списке'
                      : 'Скрыть плагин из списка',
                  visualDensity: VisualDensity.compact,
                  onPressed: onToggleHidden,
                  icon: AnimatedIconPop(
                    child: Icon(
                      isHidden
                          ? Icons.visibility_rounded
                          : Icons.visibility_off_outlined,
                      key: ValueKey<bool>(isHidden),
                      size: 18,
                    ),
                  ),
                ),
                if (onConfigure != null)
                  IconButton(
                    key: Key('plugins-config-${plugin.id}'),
                    tooltip: 'Настроить плагин',
                    visualDensity: VisualDensity.compact,
                    onPressed: onConfigure,
                    icon: const Icon(Icons.tune_rounded, size: 18),
                  ),
                if (onReload != null)
                  IconButton(
                    key: Key('plugins-reload-${plugin.id}'),
                    tooltip: 'Перезагрузить плагин',
                    visualDensity: VisualDensity.compact,
                    onPressed: onReload,
                    icon: const Icon(Icons.refresh_rounded, size: 18),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
