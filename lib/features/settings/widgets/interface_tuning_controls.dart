import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';

/// New-generation layout controls shared by the embedded Appearance panel and
/// the separate Appearance Studio window.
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
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: tokens.accent.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(
                    Icons.layers_rounded,
                    size: 18,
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
                        'Фон, материал поверхностей и расположение мини-плеера / плеера',
                        style: Theme.of(context).textTheme.bodySmall
                            ?.copyWith(fontSize: 11.5),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            _ChoiceGroup<AppBackgroundStyle>(
              title: 'Фон приложения',
              subtitle: 'Мягкое свечение акцента за контентом',
              icon: Icons.blur_on_rounded,
              options: AppBackgroundStyle.values,
              selected: appearance.backgroundStyle,
              labelOf: (value) => value.label,
              keyPrefix: 'appearance-bg',
              onChanged: notifier.setBackgroundStyle,
            ),
            const SizedBox(height: 12),
            _ChoiceGroup<AppSurfaceStyle>(
              title: 'Материал карточек',
              subtitle: 'Матовые, полупрозрачное стекло или тонкий контур',
              icon: Icons.layers_outlined,
              options: AppSurfaceStyle.values,
              selected: appearance.surfaceStyle,
              labelOf: (value) => value.label,
              keyPrefix: 'appearance-surface',
              onChanged: notifier.setSurfaceStyle,
            ),
            const SizedBox(height: 12),
            _ChoiceGroup<MiniPlayerStyle>(
              title: 'Мини-плеер',
              subtitle:
                  'Плавающая карточка или классическая закреплённая панель',
              icon: Icons.music_note_rounded,
              options: MiniPlayerStyle.values,
              selected: appearance.miniPlayerStyle,
              labelOf: (value) => value.label,
              keyPrefix: 'appearance-mini',
              onChanged: notifier.setMiniPlayerStyle,
            ),
            const SizedBox(height: 12),
            _ChoiceGroup<PlayerLayoutStyle>(
              title: 'Полноэкранный плеер',
              subtitle: 'На широком экране — обложка слева, информация справа',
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

class _ChoiceGroup<T> extends StatelessWidget {
  const _ChoiceGroup({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.options,
    required this.selected,
    required this.labelOf,
    required this.keyPrefix,
    required this.onChanged,
  });

  final String title;
  final String subtitle;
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
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(icon, size: 15, color: tokens.accent),
            const SizedBox(width: 7),
            Text(
              title,
              style: Theme.of(context).textTheme.titleSmall
                  ?.copyWith(fontWeight: FontWeight.w600),
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.only(left: 22, top: 1, bottom: 6),
          child: Text(
            subtitle,
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(fontSize: 11),
          ),
        ),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final option in options)
              ChoiceChip(
                key: Key('$keyPrefix-${_id(option)}'),
                label: Text(labelOf(option)),
                selected: option == selected,
                onSelected: (_) => onChanged(option),
                visualDensity: VisualDensity.compact,
              ),
          ],
        ),
      ],
    );
  }
}
