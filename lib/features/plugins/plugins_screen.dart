import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/di/kernel_provider.dart';
import '../../core/plugins/plugin_catalog.dart';
import '../../core/router/app_router.dart';
import '../../core/theme/app_theme.dart';
import '../../shared/widgets/smooth_animations.dart';
import 'plugin_config_dialogs.dart';

/// Dedicated "Плагины" tab showing ALL embedded built-in plugins with Russian
/// descriptions, category filters, live mount/unmount, configuration, and hide/show.
class PluginsScreen extends ConsumerStatefulWidget {
  const PluginsScreen({super.key});

  @override
  ConsumerState<PluginsScreen> createState() => _PluginsScreenState();
}

class _PluginsScreenState extends ConsumerState<PluginsScreen> {
  PluginCategory? _selectedCategory;
  String _searchQuery = '';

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
            tooltip: 'Настройки видимости плагинов',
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
          final hiddenCount =
              allPlugins.where((p) => visibility.isHidden(p.id)).length;
          final activeCount = allPlugins.where((p) => p.isMounted).length;

          final query = _searchQuery.trim().toLowerCase();
          final filtered = allPlugins.where((plugin) {
            if (!visibility.isVisibleInList(plugin.id)) return false;
            final desc = PluginCatalog.describe(plugin.id);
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

          return SingleChildScrollView(
            key: const Key('plugins-list-view'),
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Summary card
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
                                'Вшито: ${allPlugins.length} • Активно: $activeCount • '
                                'Скрыто: $hiddenCount • Профиль: ${kernel.profile.name}',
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

                // Search field
                TextField(
                  key: const Key('plugins-search-field'),
                  onChanged: (v) => setState(() => _searchQuery = v),
                  decoration: InputDecoration(
                    hintText: 'Поиск плагина по названию, ID или описанию…',
                    prefixIcon: const Icon(Icons.search_rounded, size: 19),
                    filled: true,
                    fillColor: tokens.surface,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide(color: tokens.borderSubtle),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide(color: tokens.borderSubtle),
                    ),
                  ),
                ),

                const SizedBox(height: 8),

                // Category + hidden filter chips
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                children: [
                  ChoiceChip(
                    key: const Key('plugins-cat-all'),
                    label: const Text('Все'),
                    selected: _selectedCategory == null,
                    onSelected: (_) => setState(() => _selectedCategory = null),
                  ),
                  for (final cat in PluginCategory.values)
                    ChoiceChip(
                      key: Key('plugins-cat-${cat.name}'),
                      label: Text(cat.label),
                      selected: _selectedCategory == cat,
                      onSelected: (_) =>
                          setState(() => _selectedCategory = cat),
                    ),
                  FilterChip(
                    key: const Key('plugins-toggle-hidden'),
                    avatar: Icon(
                      visibility.showHiddenPlugins
                          ? Icons.visibility_rounded
                          : Icons.visibility_off_outlined,
                      size: 16,
                    ),
                    label: Text('Скрытые ($hiddenCount)'),
                    selected: visibility.showHiddenPlugins,
                    onSelected: visibilityNotifier.setShowHiddenPlugins,
                  ),
                ],
              ),

              const SizedBox(height: 16),

              if (filtered.isEmpty)
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      children: [
                        Icon(
                          Icons.visibility_off_outlined,
                          size: 38,
                          color: tokens.textSecondary,
                        ),
                        const SizedBox(height: 10),
                        Text(
                          'Нет отображаемых плагинов',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const SizedBox(height: 6),
                        Text(
                          hiddenCount > 0
                              ? 'Часть плагинов скрыта ($hiddenCount). Включите «Скрытые» выше или восстановите видимость.'
                              : 'Попробуйте изменить запрос или категорию.',
                          textAlign: TextAlign.center,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                        if (hiddenCount > 0) ...[
                          const SizedBox(height: 12),
                          FilledButton.tonal(
                            onPressed: visibilityNotifier.unhideAll,
                            child: const Text('Показать все скрытые'),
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
                    onToggleHidden: () =>
                        visibilityNotifier.togglePluginHidden(plugin.id),
                    onReload: plugin.isMounted
                        ? () => ref
                              .read(kernelProvider.notifier)
                              .reloadPlugin(plugin.id)
                        : null,
                    onConfigure: PluginCatalog.describe(plugin.id).isConfigurable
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

class _PluginDetailCard extends StatelessWidget {
  const _PluginDetailCard({
    required this.plugin,
    required this.descriptor,
    required this.isHidden,
    required this.onToggleEnabled,
    required this.onToggleHidden,
    required this.onReload,
    required this.onConfigure,
  });

  final ManagedPluginInfo plugin;
  final PluginDescriptor descriptor;
  final bool isHidden;
  final ValueChanged<bool>? onToggleEnabled;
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
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          fontFamily: 'Consolas',
                          fontSize: 10.5,
                        ),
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
                      const Chip(
                        visualDensity: VisualDensity.compact,
                        label: Text('Встроенный'),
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
