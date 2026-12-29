import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/plugins/plugin_catalog.dart';
import '../../core/system/background_mode.dart';
import '../../core/theme/app_theme.dart';
import '../../core/update/system_update_plugin.dart';
import '../../core/update/update_installer.dart';
import '../../features/settings/widgets/update_dialog.dart';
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
class AppShell extends ConsumerStatefulWidget {
  const AppShell({super.key, required this.navigationShell});

  final StatefulNavigationShell navigationShell;

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell> {
  bool _isTextInputFocused() {
    final focusCtx = FocusManager.instance.primaryFocus?.context;
    if (focusCtx == null) return false;
    return focusCtx.widget is EditableText ||
        focusCtx.findAncestorWidgetOfExactType<EditableText>() != null;
  }

  @override
  Widget build(BuildContext context) {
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
      widget.navigationShell.goBranch(
        branch,
        initialLocation: branch == widget.navigationShell.currentIndex,
      );
    }

    int selectedFor(List<_NavItem> items) {
      return items.indexWhere(
        (item) => item.branchIndex == widget.navigationShell.currentIndex,
      );
    }

    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.keyK, control: true): () {
          if (!_isTextInputFocused()) {
            widget.navigationShell.goBranch(0, initialLocation: true);
          }
        },
        const SingleActivator(LogicalKeyboardKey.keyF, control: true): () {
          if (!_isTextInputFocused()) {
            widget.navigationShell.goBranch(2, initialLocation: true);
          }
        },
      },
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isDesktop = constraints.maxWidth >= 800;
          final animatedShell = Column(
            children: [
              const _UpdateBanner(),
              Expanded(
                child: SmoothEntrance(
                  key: ValueKey<int>(widget.navigationShell.currentIndex),
                  duration: const Duration(milliseconds: 190),
                  slideY: 5.0,
                  child: widget.navigationShell,
                ),
              ),
            ],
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
                            child: FrostedGlassBox(
                              borderRadius: 26,
                              blurSigma: 14,
                              shadows: [
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: 0.30),
                                  blurRadius: 34,
                                  offset: const Offset(0, 14),
                                ),
                              ],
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
    ),
    );
  }
}

class _UpdateBanner extends ConsumerStatefulWidget {
  const _UpdateBanner();

  @override
  ConsumerState<_UpdateBanner> createState() => _UpdateBannerState();
}

class _UpdateBannerState extends ConsumerState<_UpdateBanner> {
  String? _dismissedVersion;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final updateState = ref.watch(systemUpdateControllerProvider);
    final res = updateState.lastResult;
    final updateLatest = res?.latestVersion?.toString();
    final showUpdateBanner =
        updateState.hasUpdate &&
        res != null &&
        updateLatest != null &&
        updateLatest != _dismissedVersion;

    if (!showUpdateBanner) {
      return const SmoothExpand(visible: false, child: SizedBox.shrink());
    }

    final install = updateState.installState;
    final isDownloading = install.stage == UpdateInstallStage.downloading;
    final pct = install.fraction != null
        ? ' ${(install.fraction! * 100).round()}%'
        : '';
    final bannerText = switch (install.stage) {
      UpdateInstallStage.downloading =>
        'Скачивание OpenDeck $updateLatest…$pct',
      UpdateInstallStage.verifying =>
        'Проверка файла обновления $updateLatest…',
      UpdateInstallStage.installing => 'Установка обновления $updateLatest…',
      UpdateInstallStage.needsPermission =>
        'Нужно разрешение для установки $updateLatest',
      _ => 'Доступна новая версия OpenDeck Music $updateLatest',
    };

    return SmoothExpand(
      visible: true,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
        child: FrostedGlassBox(
          borderRadius: 16,
          blurSigma: 14,
          borderColor: tokens.accent.withValues(alpha: 0.45),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.system_update_rounded,
                    color: tokens.accent,
                    size: 18,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      bannerText,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: tokens.textPrimary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  TextButton(
                    key: const Key('app-update-banner-action'),
                    onPressed: () => showInAppUpdateDialog(
                      context,
                      ref,
                      autoStartDownload:
                          install.stage == UpdateInstallStage.idle &&
                          res.hasDirectBinaryAsset,
                    ),
                    child: Text(
                      install.isBusy
                          ? 'Открыть'
                          : install.stage == UpdateInstallStage.needsPermission
                          ? 'Разрешить'
                          : 'Обновить',
                    ),
                  ),
                  IconButton(
                    tooltip: 'Скрыть',
                    visualDensity: VisualDensity.compact,
                    onPressed: () =>
                        setState(() => _dismissedVersion = updateLatest),
                    icon: const Icon(Icons.close_rounded, size: 16),
                  ),
                ],
              ),
              if (install.isBusy) ...[
                const SizedBox(height: 6),
                ClipRRect(
                  borderRadius: BorderRadius.circular(999),
                  child: LinearProgressIndicator(
                    value: isDownloading ? install.fraction : null,
                    minHeight: 3.5,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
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
    return FrostedGlassBox(
      borderRadius: 26,
      blurSigma: 20,
      shadows: [
        BoxShadow(
          color: Colors.black.withValues(alpha: 0.26),
          blurRadius: 30,
          offset: const Offset(0, 12),
        ),
      ],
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
          if (Platform.isWindows)
            Padding(
              padding: EdgeInsets.fromLTRB(
                extended ? 14 : 0,
                4,
                extended ? 14 : 0,
                12,
              ),
              child: Align(
                alignment: extended
                    ? Alignment.centerRight
                    : Alignment.center,
                child: const _SubtleHideToTrayButton(),
              ),
            ),
        ],
      ),
    );
  }
}

class _SubtleHideToTrayButton extends ConsumerStatefulWidget {
  const _SubtleHideToTrayButton();

  @override
  ConsumerState<_SubtleHideToTrayButton> createState() =>
      _SubtleHideToTrayButtonState();
}

class _SubtleHideToTrayButtonState
    extends ConsumerState<_SubtleHideToTrayButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Tooltip(
      message: 'Скрыть в трей',
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          key: const Key('sidebar-hide-to-tray'),
          onTap: () => ref.read(backgroundModeProvider.notifier).hideToTray(),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            width: 24,
            height: 24,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(7),
              color: _hovered
                  ? tokens.accent.withValues(alpha: 0.14)
                  : Colors.transparent,
            ),
            child: Icon(
              Icons.visibility_off_outlined,
              size: 14,
              color: _hovered
                  ? tokens.textPrimary.withValues(alpha: 0.9)
                  : tokens.textSecondary.withValues(alpha: 0.36),
            ),
          ),
        ),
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
            milliseconds: (260 * tokens.animationScale).round().clamp(0, 480),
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
                      tokens.accent.withValues(alpha: 0.055),
                    ],
                  )
                : null,
            borderRadius: BorderRadius.circular(tokens.buttonRadius + 3),
            border: Border.all(
              color: selected
                  ? tokens.accent.withValues(alpha: 0.42)
                  : Colors.transparent,
            ),
            boxShadow: selected
                ? [
                    BoxShadow(
                      color: tokens.accent.withValues(
                        alpha: (0.14 * tokens.glowIntensity).clamp(0.0, 0.24),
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
              if (extended)
                AnimatedContainer(
                  duration: Duration(
                    milliseconds: (240 * tokens.animationScale).round().clamp(
                      0,
                      440,
                    ),
                  ),
                  curve: Curves.easeOutCubic,
                  width: 3,
                  height: selected ? 18 : 0,
                  margin: EdgeInsets.only(right: selected ? 9 : 0),
                  decoration: BoxDecoration(
                    color: tokens.accent,
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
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
    final hasSelection = selectedIndex >= 0 && selectedIndex < items.length;
    final animMs = (220 * tokens.animationScale).round().clamp(0, 420);

    return FrostedGlassBox(
      borderRadius: 28,
      padding: const EdgeInsets.all(5),
      shadows: [
        BoxShadow(
          color: Colors.black.withValues(alpha: 0.32),
          blurRadius: 20,
          offset: const Offset(0, 8),
        ),
      ],
      child: LayoutBuilder(
        builder: (context, constraints) {
          final count = items.length;
          final slotWidth = count > 0 ? constraints.maxWidth / count : 0.0;
          return SizedBox(
            height: 54,
            child: Stack(
              children: [
                if (count > 0 && hasSelection)
                  AnimatedPositioned(
                    duration: Duration(milliseconds: animMs),
                    curve: Curves.easeOutCubic,
                    left: slotWidth * selectedIndex,
                    top: 0,
                    bottom: 0,
                    width: slotWidth,
                    child: RepaintBoundary(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [
                              tokens.accent.withValues(alpha: 0.24),
                              tokens.accent.withValues(alpha: 0.09),
                            ],
                          ),
                          borderRadius: BorderRadius.circular(22),
                          border: Border.all(
                            color: tokens.accent.withValues(alpha: 0.40),
                          ),
                        ),
                      ),
                    ),
                  ),
                Row(
                  children: [
                    for (var i = 0; i < count; i++)
                      Expanded(
                        child: _MobileNavItem(
                          item: items[i],
                          selected: i == selectedIndex,
                          onTap: () => onSelected(i),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          );
        },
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
          child: SizedBox(
            height: 54,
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
