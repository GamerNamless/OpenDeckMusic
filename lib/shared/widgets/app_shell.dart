import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/plugins/plugin_catalog.dart';
import '../../core/theme/app_theme.dart';
import 'app_backdrop.dart';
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
    mobileCore: true,
  ),
  _NavItem(
    branchIndex: 6,
    label: 'Настройки',
    icon: Icons.tune_outlined,
    selectedIcon: Icons.tune_rounded,
  ),
];

/// Adaptive "Aurora Glass" shell used on every platform:
/// - Desktop / tablet: floating glass sidebar + rounded workspace panel.
/// - Phone: edge-to-edge content + floating mini-player and bottom dock.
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
        if (item.mobileCore &&
            (item.branchIndex != 5 || visibility.showPluginsTab))
          item,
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
          duration: const Duration(milliseconds: 220),
          slideY: 6.0,
          child: navigationShell,
        );

        if (isDesktop) {
          final extended = constraints.maxWidth >= 1040;
          final sidebarWidth = extended
              ? tokens.sidebarWidth.clamp(170.0, 236.0)
              : 72.0;
          return AppBackdrop(
            child: Scaffold(
              backgroundColor: Colors.transparent,
              body: Padding(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(
                      width: sidebarWidth,
                      child: _DesktopSidebar(
                        key: const Key('desktop-sidebar'),
                        items: desktopItems,
                        selectedIndex: selectedFor(desktopItems),
                        extended: extended,
                        onSelected: (index) => goTo(desktopItems, index),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        children: [
                          Expanded(
                            child: Container(
                              decoration: BoxDecoration(
                                color: switch (tokens.surfaceStyle) {
                                  AppSurfaceStyle.solid => tokens.surface,
                                  AppSurfaceStyle.glass => tokens.surfaceGlass,
                                  AppSurfaceStyle.outline =>
                                    tokens.surface.withValues(alpha: 0.42),
                                },
                                borderRadius: BorderRadius.circular(24),
                                border: Border.all(
                                  color: tokens.borderSubtle.withValues(
                                    alpha: tokens.borderOpacity.clamp(0.0, 1.0),
                                  ),
                                ),
                                boxShadow: [
                                  BoxShadow(
                                    color: Colors.black.withValues(alpha: 0.28),
                                    blurRadius: 32,
                                    offset: const Offset(0, 14),
                                  ),
                                ],
                              ),
                              clipBehavior: Clip.antiAlias,
                              child: animatedShell,
                            ),
                          ),
                          const SizedBox(height: 8),
                          const MiniPlayerBar(),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        }

        return AppBackdrop(
          child: Scaffold(
            backgroundColor: Colors.transparent,
            body: SafeArea(bottom: false, child: animatedShell),
            bottomNavigationBar: SafeArea(
              top: false,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const MiniPlayerBar(),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(10, 8, 10, 6),
                    child: _MobileNavBar(
                      key: const Key('mobile-nav-bar'),
                      items: mobileItems,
                      selectedIndex: selectedFor(mobileItems),
                      onSelected: (index) => goTo(mobileItems, index),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _DesktopSidebar extends StatelessWidget {
  const _DesktopSidebar({
    super.key,
    required this.items,
    required this.selectedIndex,
    required this.extended,
    required this.onSelected,
  });

  final List<_NavItem> items;
  final int selectedIndex;
  final bool extended;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final border = tokens.borderSubtle.withValues(
      alpha: tokens.borderOpacity.clamp(0.0, 1.0),
    );
    return Container(
      decoration: BoxDecoration(
        color: switch (tokens.surfaceStyle) {
          AppSurfaceStyle.solid => tokens.surface,
          AppSurfaceStyle.glass => tokens.surfaceGlass,
          AppSurfaceStyle.outline => tokens.surface.withValues(alpha: 0.42),
        },
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: border),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.24),
            blurRadius: 28,
            offset: const Offset(0, 12),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: extended
            ? CrossAxisAlignment.stretch
            : CrossAxisAlignment.center,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(
              extended ? 16 : 0,
              extended ? 18 : 16,
              extended ? 14 : 0,
              8,
            ),
            child: extended
                ? Row(
                    children: [
                      const OpenDeckLogo(size: 34),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'OpenDeck',
                              maxLines: 1,
                              overflow: TextOverflow.fade,
                              softWrap: false,
                              style: Theme.of(context).textTheme.titleLarge
                                  ?.copyWith(fontWeight: FontWeight.w800),
                            ),
                            Text(
                              'MUSIC STUDIO',
                              style: Theme.of(context).textTheme.labelMedium
                                  ?.copyWith(
                                    fontSize: 8.5,
                                    letterSpacing: 1.4,
                                    color: tokens.accent,
                                    fontWeight: FontWeight.w700,
                                  ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  )
                : const Center(child: OpenDeckLogo(size: 32)),
          ),
          if (extended)
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 10, 16, 8),
              child: Text(
                'НАВИГАЦИЯ',
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  fontSize: 9.5,
                  letterSpacing: 1.2,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          Expanded(
            child: ListView.builder(
              padding: EdgeInsets.fromLTRB(10, 2, 10, 10),
              itemCount: items.length,
              itemBuilder: (context, index) => _SidebarItem(
                item: items[index],
                selected: index == selectedIndex,
                extended: extended,
                onTap: () => onSelected(index),
              ),
            ),
          ),
          if (extended)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
              child: Row(
                children: [
                  Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                      color: tokens.accentSecondary,
                      shape: BoxShape.circle,
                      boxShadow: [
                        BoxShadow(
                          color: tokens.accentSecondary.withValues(alpha: 0.5),
                          blurRadius: 8,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Твой звук. Твои правила.',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall
                          ?.copyWith(fontSize: 10.5),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _SidebarItem extends StatelessWidget {
  const _SidebarItem({
    required this.item,
    required this.selected,
    required this.extended,
    required this.onTap,
  });

  final _NavItem item;
  final bool selected;
  final bool extended;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final color = selected ? tokens.accent : tokens.textSecondary;
    final itemContent = Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(tokens.buttonRadius + 3),
        onTap: onTap,
        child: AnimatedContainer(
          duration: Duration(
            milliseconds: (200 * tokens.animationScale).round().clamp(0, 360),
          ),
          curve: Curves.easeOutCubic,
          height: 46,
          margin: const EdgeInsets.only(bottom: 4),
          padding: EdgeInsets.symmetric(horizontal: extended ? 12 : 0),
          decoration: BoxDecoration(
            gradient: selected
                ? LinearGradient(
                    colors: [
                      tokens.accent.withValues(alpha: 0.22),
                      tokens.accent.withValues(alpha: 0.045),
                    ],
                  )
                : null,
            borderRadius: BorderRadius.circular(tokens.buttonRadius + 3),
            border: Border.all(
              color: selected
                  ? tokens.accent.withValues(alpha: 0.38)
                  : Colors.transparent,
            ),
            boxShadow: selected
                ? [
                    BoxShadow(
                      color: tokens.accent.withValues(
                        alpha: (0.12 * tokens.glowIntensity).clamp(0.0, 0.22),
                      ),
                      blurRadius: 18,
                    ),
                  ]
                : null,
          ),
          child: Row(
            mainAxisAlignment: extended
                ? MainAxisAlignment.start
                : MainAxisAlignment.center,
            children: [
              Icon(
                selected ? item.selectedIcon : item.icon,
                size: 20,
                color: color,
              ),
              if (extended) ...[
                const SizedBox(width: 11),
                Expanded(
                  child: Text(
                    item.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: selected
                          ? tokens.textPrimary
                          : tokens.textSecondary,
                      fontSize: 12.5,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    ),
                  ),
                ),
                if (selected)
                  Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                      color: tokens.accent,
                      shape: BoxShape.circle,
                    ),
                  ),
              ],
            ],
          ),
        ),
      ),
    );
    return Tooltip(
      message: extended ? '' : item.label,
      waitDuration: const Duration(milliseconds: 350),
      child: itemContent,
    );
  }
}

class _MobileNavBar extends StatelessWidget {
  const _MobileNavBar({
    super.key,
    required this.items,
    required this.selectedIndex,
    required this.onSelected,
  });

  final List<_NavItem> items;
  final int selectedIndex;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: switch (tokens.surfaceStyle) {
          AppSurfaceStyle.solid => tokens.surface,
          AppSurfaceStyle.glass => tokens.surfaceGlass,
          AppSurfaceStyle.outline => tokens.surface.withValues(alpha: 0.42),
        },
        borderRadius: BorderRadius.circular(23),
        border: Border.all(
          color: tokens.borderSubtle.withValues(
            alpha: tokens.borderOpacity.clamp(0.0, 1.0),
          ),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.34),
            blurRadius: 24,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Row(
        children: [
          for (var i = 0; i < items.length; i++)
            Expanded(
              child: _MobileNavItem(
                item: items[i],
                selected: i == selectedIndex,
                onTap: () => onSelected(i),
              ),
            ),
        ],
      ),
    );
  }
}

class _MobileNavItem extends StatelessWidget {
  const _MobileNavItem({
    required this.item,
    required this.selected,
    required this.onTap,
  });

  final _NavItem item;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Tooltip(
      message: item.label,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          key: Key('mobile-nav-${item.branchIndex}'),
          borderRadius: BorderRadius.circular(18),
          onTap: onTap,
          child: AnimatedContainer(
            duration: Duration(
              milliseconds: (180 * tokens.animationScale).round().clamp(0, 320),
            ),
            curve: Curves.easeOutCubic,
            height: 52,
            decoration: BoxDecoration(
              gradient: selected
                  ? LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        tokens.accent.withValues(alpha: 0.22),
                        tokens.accent.withValues(alpha: 0.06),
                      ],
                    )
                  : null,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: selected
                    ? tokens.accent.withValues(alpha: 0.34)
                    : Colors.transparent,
              ),
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  selected ? item.selectedIcon : item.icon,
                  size: 20,
                  color: selected ? tokens.accent : tokens.textSecondary,
                ),
                const SizedBox(height: 2),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 2),
                  child: Text(
                    item.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: selected
                          ? tokens.textPrimary
                          : tokens.textSecondary,
                      fontSize: 9.5,
                      height: 1.05,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    ),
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
