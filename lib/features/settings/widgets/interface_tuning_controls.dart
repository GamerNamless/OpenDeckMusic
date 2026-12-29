import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';

/// Sleek segmented layout controls shared by the embedded Appearance panel and
/// the standalone Appearance Studio window.
class InterfaceTuningControls extends ConsumerWidget {
  const InterfaceTuningControls({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = context.tokens;
    final appearance = ref.watch(appearanceProvider);
    final notifier = ref.read(appearanceProvider.notifier);

    return Card(
      key: const Key('appearance-interface-tuning'),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    color: tokens.accent.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(
                    Icons.layers_rounded,
                    size: 17,
                    color: tokens.accent,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Атмосфера и компоновка',
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(fontWeight: FontWeight.w700),
                      ),
                      Text(
                        'Фон, стиль карточек, мини-плеер и раскладка плеера',
                        style: Theme.of(context).textTheme.bodySmall
                            ?.copyWith(fontSize: 11.5),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            _SegmentedOptionRow<AppBackgroundStyle>(
              title: 'Фон приложения',
              icon: Icons.blur_on_rounded,
              options: AppBackgroundStyle.values,
              selected: appearance.backgroundStyle,
              labelOf: (value) => value.label,
              keyPrefix: 'appearance-bg',
              onChanged: notifier.setBackgroundStyle,
            ),
            const SizedBox(height: 10),
            _SegmentedOptionRow<AppSurfaceStyle>(
              title: 'Материал карточек',
              icon: Icons.layers_outlined,
              options: AppSurfaceStyle.values,
              selected: appearance.surfaceStyle,
              labelOf: (value) => value.label,
              keyPrefix: 'appearance-surface',
              onChanged: notifier.setSurfaceStyle,
            ),
            const SizedBox(height: 10),
            _SegmentedOptionRow<MiniPlayerStyle>(
              title: 'Мини-плеер',
              icon: Icons.music_note_rounded,
              options: MiniPlayerStyle.values,
              selected: appearance.miniPlayerStyle,
              labelOf: (value) => value.label,
              keyPrefix: 'appearance-mini',
              onChanged: notifier.setMiniPlayerStyle,
            ),
            const SizedBox(height: 10),
            _SegmentedOptionRow<PlayerLayoutStyle>(
              title: 'Полноэкранный плеер',
              icon: Icons.aspect_ratio_rounded,
              options: PlayerLayoutStyle.values,
              selected: appearance.playerLayoutStyle,
              labelOf: (value) => value.label,
              keyPrefix: 'appearance-player-layout',
              onChanged: notifier.setPlayerLayoutStyle,
            ),
          ],
        ),
      ),
    );
  }
}

class _SegmentedOptionRow<T> extends StatelessWidget {
  const _SegmentedOptionRow({
    required this.title,
    required this.icon,
    required this.options,
    required this.selected,
    required this.labelOf,
    required this.keyPrefix,
    required this.onChanged,
  });

  final String title;
  final IconData icon;
  final List<T> options;
  final T selected;
  final String Function(T value) labelOf;
  final String keyPrefix;
  final ValueChanged<T> onChanged;

  String _id(T value) => value.toString().split('.').last;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final animMs = (160 * tokens.animationScale).round().clamp(0, 260);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(icon, size: 14, color: tokens.accent),
            const SizedBox(width: 6),
            Text(
              title,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                fontWeight: FontWeight.w700,
                color: tokens.textPrimary,
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
            color: tokens.surfaceElevated.withValues(alpha: 0.72),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: tokens.borderSubtle.withValues(alpha: 0.65),
            ),
          ),
          child: Wrap(
            spacing: 4,
            runSpacing: 4,
            children: [
              for (final option in options)
                Material(
                  color: Colors.transparent,
                  child: InkWell(
                    key: Key('$keyPrefix-${_id(option)}'),
                    borderRadius: BorderRadius.circular(11),
                    onTap: () => onChanged(option),
                    child: AnimatedContainer(
                      duration: Duration(milliseconds: animMs),
                      curve: Curves.easeOutCubic,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 11,
                        vertical: 7,
                      ),
                      decoration: BoxDecoration(
                        color: option == selected
                            ? tokens.accent.withValues(alpha: 0.22)
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(11),
                        border: Border.all(
                          color: option == selected
                              ? tokens.accent.withValues(alpha: 0.55)
                              : Colors.transparent,
                        ),
                      ),
                      child: Text(
                        labelOf(option),
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: option == selected
                              ? FontWeight.w700
                              : FontWeight.w500,
                          color: option == selected
                              ? tokens.textPrimary
                              : tokens.textSecondary,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
