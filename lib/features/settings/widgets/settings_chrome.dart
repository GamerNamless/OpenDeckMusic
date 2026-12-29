import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/update/system_update_plugin.dart';
import '../../../core/update/update_checker.dart';
import '../../../shared/widgets/smooth_animations.dart';

class SettingsGroupHeader extends StatelessWidget {
  const SettingsGroupHeader({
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

class SettingsNavPill extends StatelessWidget {
  const SettingsNavPill({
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

class SettingsQuickHub extends StatelessWidget {
  const SettingsQuickHub({
    super.key,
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
        const spacing = 8.0;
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
                          color: t.highlight
                              ? tokens.accent
                              : tokens.textSecondary,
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

class SettingsServiceBadge extends StatelessWidget {
  const SettingsServiceBadge({
    super.key,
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
