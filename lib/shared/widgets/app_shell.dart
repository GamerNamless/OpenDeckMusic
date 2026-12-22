import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/plugins/plugin_catalog.dart';
import '../../core/theme/app_theme.dart';
import 'mini_player_bar.dart';
import 'opendeck_logo.dart';
import 'smooth_animations.dart';

class _NavItem {
  const _NavItem({
    required this.branchIndex,
    required this.label,
    required this.icon,
    required this.selectedIcon,
    this.mobileCore = true,
  });

  final int branchIndex;
  final String label;
  final IconData icon;
  final IconData selectedIcon;
  final bool mobileCore;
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
    label: 'Коллекция',
    icon: Icons.collections_bookmark_outlined,
    selectedIcon: Icons.collections_bookmark_rounded,
  ),
  _NavItem(
    branchIndex: 2,
    label: 'Медиатека',
    icon: Icons.library_music_outlined,
    selectedIcon: Icons.library_music_rounded,
  ),
  _NavItem(
    branchIndex: 3,
    label: 'Очередь',
    icon: Icons.queue_music_outlined,
    selectedIcon: Icons.queue_music_rounded,
  ),
  _NavItem(
    branchIndex: 4,
    label: 'Стример',
    icon: Icons.live_tv_outlined,
    selectedIcon: Icons.live_tv_rounded,
    mobileCore: false,
  ),
  _NavItem(
    branchIndex: 5,
    label: 'Плагины',
    icon: Icons.extension_outlined,
    selectedIcon: Icons.extension_rounded,
    mobileCore: false,
  ),
  _NavItem(
    branchIndex: 6,
    label: 'Настройки',
    icon: Icons.tune_outlined,
    selectedIcon: Icons.tune_rounded,
  ),
];

/// Adaptive shell:
/// - Desktop (`>= 800 px`): sleek left navigation rail with OpenDeckLogo,
///   Collections, Streamer OBS Studio & Plugins tabs + bottom mini-player.
/// - Mobile (`< 800 px`): clean 5-tab bottom navigation bar + mini-player.
class AppShell extends ConsumerWidget {
  const AppShell({super.key, required this.navigationShell});

  final StatefulNavigationShell navigationShell;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = context.tokens;
    final visibility = ref.watch(pluginVisibilityProvider);

    final desktopItems = [
      for (final item in _allNavItems)
        if ((item.branchIndex != 4 || visibility.showStreamerTab) &&
            (item.branchIndex != 5 || visibility.showPluginsTab))
          item,
    ];
    final mobileItems = [
      for (final item in _allNavItems)
        if (item.mobileCore) item,
    ];

    void goTo(List<_NavItem> items, int index) {
      final branch = items[index].branchIndex;
      navigationShell.goBranch(
        branch,
        initialLocation: branch == navigationShell.currentIndex,
      );
    }

    int selectedFor(List<_NavItem> items) {
      final idx = items.indexWhere(
        (item) => item.branchIndex == navigationShell.currentIndex,
      );
      return idx >= 0 ? idx : 0;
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
          final extended = constraints.maxWidth >= 1060;
          return Scaffold(
            body: Column(
              children: [
                Expanded(
                  child: Row(
                    children: [
                      NavigationRail(
                        selectedIndex: selectedFor(desktopItems),
                        onDestinationSelected: (i) => goTo(desktopItems, i),
                        extended: extended,
                        minWidth: 62,
                        minExtendedWidth: tokens.sidebarWidth,
                        leading: Padding(
                          padding: const EdgeInsets.fromLTRB(10, 12, 10, 14),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const OpenDeckLogo(size: 30),
                              if (extended) ...[
                                const SizedBox(width: 9),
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
                          for (final item in desktopItems)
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
                selectedIndex: selectedFor(mobileItems),
                onDestinationSelected: (i) => goTo(mobileItems, i),
                destinations: [
                  for (final item in mobileItems)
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
