import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/plugins/plugin_catalog.dart';
import '../../core/theme/app_theme.dart';
import 'mini_player_bar.dart';
import 'smooth_animations.dart';

class _NavItem {
  const _NavItem({
    required this.branchIndex,
    required this.label,
    required this.icon,
    required this.selectedIcon,
  });

  final int branchIndex;
  final String label;
  final IconData icon;
  final IconData selectedIcon;
}

const _allNavItems = <_NavItem>[
  _NavItem(
    branchIndex: 0,
    label: 'Волна',
    icon: Icons.waves_outlined,
    selectedIcon: Icons.waves_rounded,
  ),
  _NavItem(
    branchIndex: 1,
    label: 'Медиатека',
    icon: Icons.library_music_outlined,
    selectedIcon: Icons.library_music_rounded,
  ),
  _NavItem(
    branchIndex: 2,
    label: 'Очередь',
    icon: Icons.queue_music_outlined,
    selectedIcon: Icons.queue_music_rounded,
  ),
  _NavItem(
    branchIndex: 3,
    label: 'Плагины',
    icon: Icons.extension_outlined,
    selectedIcon: Icons.extension_rounded,
  ),
  _NavItem(
    branchIndex: 4,
    label: 'Настройки',
    icon: Icons.tune_outlined,
    selectedIcon: Icons.tune_rounded,
  ),
];

/// Adaptive shell:
/// - Desktop (`>= 800 px`): left navigation rail + content + bottom mini-player.
/// - Mobile (`< 800 px`): content + mini-player + bottom navigation bar.
/// Respects [pluginVisibilityProvider] so the "Плагины" tab can be shown or hidden live.
class AppShell extends ConsumerWidget {
  const AppShell({super.key, required this.navigationShell});

  final StatefulNavigationShell navigationShell;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = context.tokens;
    final showPluginsTab = ref.watch(
      pluginVisibilityProvider.select((s) => s.showPluginsTab),
    );

    final visibleItems = [
      for (final item in _allNavItems)
        if (item.branchIndex != 3 || showPluginsTab) item,
    ];

    final visualIndex = visibleItems.indexWhere(
      (item) => item.branchIndex == navigationShell.currentIndex,
    );
    final selectedIndex = visualIndex >= 0 ? visualIndex : 0;

    void onDestinationSelected(int index) {
      final branch = visibleItems[index].branchIndex;
      navigationShell.goBranch(
        branch,
        initialLocation: branch == navigationShell.currentIndex,
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final isDesktop = constraints.maxWidth >= 800;

        final animatedShell = SmoothEntrance(
          key: ValueKey<int>(navigationShell.currentIndex),
          duration: const Duration(milliseconds: 200),
          slideY: 6.0,
          child: navigationShell,
        );

        if (isDesktop) {
          return Scaffold(
            body: Column(
              children: [
                Expanded(
                  child: Row(
                    children: [
                      NavigationRail(
                        selectedIndex: selectedIndex,
                        onDestinationSelected: onDestinationSelected,
                        extended: constraints.maxWidth >= 1060,
                        minWidth: 62,
                        minExtendedWidth: 180,
                        leading: Padding(
                          padding: const EdgeInsets.fromLTRB(10, 14, 10, 16),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              AnimatedContainer(
                                duration: const Duration(milliseconds: 220),
                                width: 28,
                                height: 28,
                                decoration: BoxDecoration(
                                  color: tokens.accent,
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: const Icon(
                                  Icons.graphic_eq_rounded,
                                  color: Color(0xFF0E0F12),
                                  size: 17,
                                ),
                              ),
                              if (constraints.maxWidth >= 1060) ...[
                                const SizedBox(width: 8),
                                Text(
                                  'OpenDeck',
                                  style: Theme.of(context).textTheme.titleMedium
                                      ?.copyWith(
                                        fontWeight: FontWeight.w800,
                                        letterSpacing: -0.4,
                                      ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        destinations: [
                          for (final item in visibleItems)
                            NavigationRailDestination(
                              icon: Icon(item.icon, size: 20),
                              selectedIcon: Icon(item.selectedIcon, size: 20),
                              label: Text(item.label),
                            ),
                        ],
                      ),
                      VerticalDivider(width: 1, color: tokens.borderSubtle),
                      Expanded(child: animatedShell),
                    ],
                  ),
                ),
                const MiniPlayerBar(),
              ],
            ),
          );
        }

        return Scaffold(
          body: animatedShell,
          bottomNavigationBar: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const MiniPlayerBar(),
              NavigationBar(
                selectedIndex: selectedIndex,
                onDestinationSelected: onDestinationSelected,
                destinations: [
                  for (final item in visibleItems)
                    NavigationDestination(
                      icon: Icon(item.icon),
                      selectedIcon: Icon(item.selectedIcon),
                      label: item.label,
                    ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}
