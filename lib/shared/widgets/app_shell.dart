import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';
import 'mini_player_bar.dart';

class _NavItem {
  const _NavItem({
    required this.label,
    required this.icon,
    required this.selectedIcon,
  });

  final String label;
  final IconData icon;
  final IconData selectedIcon;
}

const _navItems = [
  _NavItem(
    label: 'Волна',
    icon: Icons.waves_outlined,
    selectedIcon: Icons.waves_rounded,
  ),
  _NavItem(
    label: 'Медиатека',
    icon: Icons.library_music_outlined,
    selectedIcon: Icons.library_music_rounded,
  ),
  _NavItem(
    label: 'Очередь',
    icon: Icons.queue_music_outlined,
    selectedIcon: Icons.queue_music_rounded,
  ),
  _NavItem(
    label: 'Настройки',
    icon: Icons.tune_outlined,
    selectedIcon: Icons.tune_rounded,
  ),
];

/// Adaptive shell:
/// - Desktop (`>= 800 px`): left navigation rail + content + bottom mini-player.
/// - Mobile (`< 800 px`): content + mini-player + bottom navigation bar.
class AppShell extends StatelessWidget {
  const AppShell({super.key, required this.navigationShell});

  final StatefulNavigationShell navigationShell;

  void _onDestinationSelected(int index) {
    navigationShell.goBranch(
      index,
      initialLocation: index == navigationShell.currentIndex,
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;

    return LayoutBuilder(
      builder: (context, constraints) {
        final isDesktop = constraints.maxWidth >= 800;

        if (isDesktop) {
          return Scaffold(
            body: Column(
              children: [
                Expanded(
                  child: Row(
                    children: [
                      NavigationRail(
                        selectedIndex: navigationShell.currentIndex,
                        onDestinationSelected: _onDestinationSelected,
                        extended: constraints.maxWidth >= 1100,
                        minExtendedWidth: 210,
                        leading: Padding(
                          padding: const EdgeInsets.fromLTRB(12, 20, 12, 24),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: 32,
                                height: 32,
                                decoration: BoxDecoration(
                                  color: tokens.accent,
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: const Icon(
                                  Icons.graphic_eq_rounded,
                                  color: Color(0xFF0E0F12),
                                  size: 20,
                                ),
                              ),
                              if (constraints.maxWidth >= 1100) ...[
                                const SizedBox(width: 10),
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
                          for (final item in _navItems)
                            NavigationRailDestination(
                              icon: Icon(item.icon),
                              selectedIcon: Icon(item.selectedIcon),
                              label: Text(item.label),
                            ),
                        ],
                      ),
                      VerticalDivider(width: 1, color: tokens.borderSubtle),
                      Expanded(child: navigationShell),
                    ],
                  ),
                ),
                const MiniPlayerBar(),
              ],
            ),
          );
        }

        return Scaffold(
          body: navigationShell,
          bottomNavigationBar: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const MiniPlayerBar(),
              NavigationBar(
                selectedIndex: navigationShell.currentIndex,
                onDestinationSelected: _onDestinationSelected,
                destinations: [
                  for (final item in _navItems)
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
