import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import '../../../core/logging/app_logger.dart';
import '../../../core/theme/app_theme.dart';
import '../../../shared/widgets/opendeck_logo.dart';
import '../../../shared/widgets/smooth_animations.dart';
import 'appearance_studio_window.dart';
import 'color_wheel_picker.dart';
import 'interface_tuning_controls.dart';

/// Redesigned, eye-friendly "Внешний вид" customization studio:
/// - Live mini-UI preview reacting immediately to every slider and color
/// - Visual Style Gallery cards (built-in + user-saved) with Save / Export / Import JSON
/// - Full custom RGB/HEX color pickers for all 6 theme roles
/// - Player visuals: Visualizer style (Circular Aura behind cover / Bars / Mirror / Dots), Cover Shape
/// - Geometry, Density, UI Scale, Border Opacity, Glow Intensity, Sidebar Width, Animation Speed
class AppearanceCustomizationPanel extends ConsumerStatefulWidget {
  const AppearanceCustomizationPanel({super.key});

  @override
  ConsumerState<AppearanceCustomizationPanel> createState() =>
      _AppearanceCustomizationPanelState();
}

class _AppearanceCustomizationPanelState
    extends ConsumerState<AppearanceCustomizationPanel> {
  String? _styleStatus;

  Future<void> _openSaveStyleDialog(AppearanceSettings current) async {
    final name = await showDialog<String?>(
      context: context,
      builder: (_) => const _StyleNameDialog(),
    );
    if (name == null || name.trim().isEmpty) return;
    ref.read(savedStylesProvider.notifier).saveStyle(name, current);
    ref.read(appLogHubProvider).info('Theme', 'Сохранён стиль: $name');
    if (mounted) {
      setState(() => _styleStatus = 'Стиль «$name» сохранён в вашу галерею.');
    }
  }

  Future<void> _exportStyleJson(AppearanceSettings current) async {
    final jsonStr = ref
        .read(appearanceProvider.notifier)
        .exportStyleJson(styleName: 'OpenDeck Custom');
    await Clipboard.setData(ClipboardData(text: jsonStr));
    String? savedFile;
    try {
      final docs = await getApplicationDocumentsDirectory();
      final stamp = DateTime.now().millisecondsSinceEpoch;
      final file = File(
        '${docs.path}${Platform.pathSeparator}opendeck_style_$stamp.json',
      );
      await file.writeAsString(jsonStr, flush: true);
      savedFile = file.path;
    } catch (_) {}

    if (mounted) {
      setState(() {
        _styleStatus = savedFile != null
            ? 'JSON скопирован и сохранён в $savedFile'
            : 'JSON стиля скопирован в буфер обмена.';
      });
    }
  }

  Future<void> _openImportStyleDialog() async {
    final raw = await showDialog<String?>(
      context: context,
      builder: (_) => const _ImportStyleDialog(),
    );
    if (raw == null || raw.trim().isEmpty) return;

    var payload = raw.trim();
    if (!payload.startsWith('{') && File(payload).existsSync()) {
      try {
        payload = File(payload).readAsStringSync();
      } catch (_) {}
    }

    final ok = ref.read(appearanceProvider.notifier).importStyleJson(payload);
    if (mounted) {
      setState(() {
        _styleStatus = ok
            ? 'Стиль успешно загружен и применён!'
            : 'Не удалось прочитать JSON. Проверьте формат или путь к файлу.';
      });
    }
  }

  Future<void> _pickColor({
    required String title,
    required Color initial,
    required ValueChanged<Color> onPicked,
  }) async {
    final chosen = await showColorWheelDialog(
      context: context,
      title: title,
      initial: initial,
    );
    if (chosen != null) onPicked(chosen);
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final appearance = ref.watch(appearanceProvider);
    final notifier = ref.read(appearanceProvider.notifier);
    final savedStyles = ref.watch(savedStylesProvider);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 0. Dedicated Separate Appearance Studio Window Launcher
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(tokens.cardRadius),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                tokens.accent.withValues(alpha: 0.24),
                tokens.accentSecondary.withValues(alpha: 0.14),
                tokens.surface,
              ],
            ),
            border: Border.all(color: tokens.accent.withValues(alpha: 0.45)),
          ),
          child: LayoutBuilder(
            builder: (context, box) {
              final narrow = box.maxWidth < 460;
              final headerRow = Row(
                children: [
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: tokens.accent.withValues(alpha: 0.2),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(
                      Icons.auto_fix_high_rounded,
                      color: tokens.accent,
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Отдельный редактор внешнего вида',
                          style: Theme.of(context).textTheme.titleMedium
                              ?.copyWith(fontWeight: FontWeight.w800),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Полная настройка цветов, лучей бита, обложки, скруглений, стекла, шрифтов и стилей с живым предпросмотром.',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                ],
              );
              final openBtn = FilledButton.icon(
                key: const Key('open-appearance-studio-btn'),
                onPressed: () => openAppearanceStudioWindow(context),
                icon: const Icon(Icons.open_in_new_rounded, size: 17),
                label: const Text('Открыть редактор'),
              );
              if (narrow) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [headerRow, const SizedBox(height: 12), openBtn],
                );
              }
              return Row(
                children: [
                  Expanded(child: headerRow),
                  const SizedBox(width: 12),
                  openBtn,
                ],
              );
            },
          ),
        ),
        const SizedBox(height: 12),

        // 0.5. Live Interactive Mini-Preview Card
        _LiveThemePreviewBanner(appearance: appearance, tokens: tokens),
        const SizedBox(height: 12),

        // 1. Visual Styles Gallery + Save / Load / Export / Import
        Card(
          key: const Key('appearance-styles-card'),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _SectionHeader(
                  icon: Icons.auto_awesome_rounded,
                  title: 'Галерея стилей',
                  subtitle: 'Применяйте готовые темы или сохраняйте и делитесь своими',
                  trailing: TextButton.icon(
                    key: const Key('appearance-reset-btn'),
                    onPressed: () {
                      notifier.resetDefaults();
                      setState(() => _styleStatus = 'Возвращён базовый стиль.');
                    },
                    icon: const Icon(Icons.restart_alt_rounded, size: 16),
                    label: const Text('Сброс'),
                  ),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    for (final style in savedStyles)
                      _VisualStyleCard(
                        style: style,
                        isActive:
                            style.settings.accentColor ==
                                appearance.accentColor &&
                            style.settings.mode == appearance.mode &&
                            style.settings.customCanvasColor ==
                                appearance.customCanvasColor,
                        onApply: () {
                          notifier.applySettings(style.settings);
                          setState(
                            () => _styleStatus =
                                'Применён стиль «${style.name}».',
                          );
                        },
                        onDelete: style.isBuiltIn
                            ? null
                            : () => ref
                                  .read(savedStylesProvider.notifier)
                                  .deleteStyle(style.id),
                      ),
                  ],
                ),
                const SizedBox(height: 14),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.tonalIcon(
                      key: const Key('appearance-save-style-btn'),
                      onPressed: () => _openSaveStyleDialog(appearance),
                      icon: const Icon(Icons.bookmark_add_outlined, size: 17),
                      label: const Text('Сохранить стиль'),
                    ),
                    OutlinedButton.icon(
                      key: const Key('appearance-export-style-btn'),
                      onPressed: () => _exportStyleJson(appearance),
                      icon: const Icon(Icons.ios_share_rounded, size: 16),
                      label: const Text('Экспорт JSON'),
                    ),
                    OutlinedButton.icon(
                      key: const Key('appearance-import-style-btn'),
                      onPressed: _openImportStyleDialog,
                      icon: const Icon(Icons.file_download_outlined, size: 16),
                      label: const Text('Загрузить JSON'),
                    ),
                  ],
                ),
                if (_styleStatus != null) ...[
                  const SizedBox(height: 10),
                  Text(
                    _styleStatus!,
                    key: const Key('appearance-style-status'),
                    style: Theme.of(context).textTheme.bodySmall
                        ?.copyWith(color: tokens.accentSecondary),
                  ),
                ],
              ],
            ),
          ),
        ),

        const SizedBox(height: 12),

        // 2. Full Color Palette (Circular Color Wheel, no AMOLED switch!)
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const _SectionHeader(
                  icon: Icons.palette_outlined,
                  title: 'Цветовая палитра',
                  subtitle:
                      'Готовые акценты и круговой выбор любого цвета (HSV)',
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final preset in AccentPreset.presets)
                      _AccentPresetChip(
                        preset: preset,
                        selected: appearance.accentId == preset.id,
                        onTap: () {
                          notifier.selectAccentPreset(preset);
                          ref
                              .read(appLogHubProvider)
                              .info('Theme', 'Выбрана палитра: ${preset.name}');
                        },
                      ),
                  ],
                ),
                const Divider(height: 24),
                Text(
                  'Индивидуальные цвета элементов (круг цвета)',
                  style: Theme.of(context).textTheme.titleMedium
                      ?.copyWith(fontSize: 13),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    _ColorSlotButton(
                      key: const Key('color-slot-accent'),
                      label: 'Акцент',
                      color: tokens.accent,
                      onTap: () => _pickColor(
                        title: 'Основной акцент',
                        initial: tokens.accent,
                        onPicked: (c) => notifier.setCustomColors(accent: c),
                      ),
                    ),
                    _ColorSlotButton(
                      key: const Key('color-slot-secondary'),
                      label: 'Доп. акцент',
                      color: tokens.accentSecondary,
                      onTap: () => _pickColor(
                        title: 'Дополнительный акцент',
                        initial: tokens.accentSecondary,
                        onPicked: (c) => notifier.setCustomColors(secondary: c),
                      ),
                    ),
                    _ColorSlotButton(
                      key: const Key('color-slot-canvas'),
                      label: 'Фон окна',
                      color: tokens.canvas,
                      onTap: () => _pickColor(
                        title: 'Фон приложения (Canvas)',
                        initial: tokens.canvas,
                        onPicked: (c) => notifier.setCustomColors(canvas: c),
                      ),
                    ),
                    _ColorSlotButton(
                      key: const Key('color-slot-surface'),
                      label: 'Карточки',
                      color: tokens.surface,
                      onTap: () => _pickColor(
                        title: 'Поверхность карточек',
                        initial: tokens.surface,
                        onPicked: (c) => notifier.setCustomColors(surface: c),
                      ),
                    ),
                    _ColorSlotButton(
                      key: const Key('color-slot-elevated'),
                      label: 'Панели',
                      color: tokens.surfaceElevated,
                      onTap: () => _pickColor(
                        title: 'Вторичные панели и мини-плеер',
                        initial: tokens.surfaceElevated,
                        onPicked: (c) => notifier.setCustomColors(elevated: c),
                      ),
                    ),
                    _ColorSlotButton(
                      key: const Key('color-slot-border'),
                      label: 'Рамки',
                      color: tokens.borderSubtle,
                      onTap: () => _pickColor(
                        title: 'Цвет рамок и разделителей',
                        initial: tokens.borderSubtle,
                        onPicked: (c) => notifier.setCustomColors(border: c),
                      ),
                    ),
                    _ColorSlotButton(
                      key: const Key('color-slot-text'),
                      label: 'Текст',
                      color: tokens.textPrimary,
                      onTap: () => _pickColor(
                        title: 'Основной цвет текста',
                        initial: tokens.textPrimary,
                        onPicked: (c) => notifier.setCustomColors(text: c),
                      ),
                    ),
                    _ColorSlotButton(
                      key: const Key('color-slot-secondary-text'),
                      label: 'Подписи',
                      color: tokens.textSecondary,
                      onTap: () => _pickColor(
                        title: 'Цвет подзаголовков и описаний',
                        initial: tokens.textSecondary,
                        onPicked: (c) =>
                            notifier.setCustomColors(secondaryText: c),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),

        const SizedBox(height: 12),

        // 3. Player & Cover Visuals (without beat visualizer)
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const _SectionHeader(
                  icon: Icons.album_outlined,
                  title: 'Плеер и обложка',
                  subtitle: 'Форма, размер обложки, бейджи и компактность мини-плеера',
                ),
                const SizedBox(height: 12),
                Text(
                  'Форма обложки в полноэкранном плеере',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final shape in CoverArtShape.values)
                      ChoiceChip(
                        key: Key('cover-shape-${shape.name}'),
                        label: Text(shape.label),
                        selected: appearance.coverShape == shape,
                        onSelected: (_) => notifier.setCoverShape(shape),
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                _LabeledSlider(
                  label: 'Размер обложки в плеере',
                  valueText: '${appearance.coverSize.round()} px',
                  value: appearance.coverSize,
                  min: 170,
                  max: 248,
                  divisions: 13,
                  onChanged: notifier.setCoverSize,
                ),
                _LabeledSlider(
                  label: 'Высота нижнего мини-плеера',
                  valueText: '${appearance.miniPlayerHeight.round()} px',
                  value: appearance.miniPlayerHeight,
                  min: 50,
                  max: 76,
                  divisions: 13,
                  onChanged: notifier.setMiniPlayerHeight,
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Мягкий фоновый градиент (Ambient Glow)'),
                  subtitle: const Text(
                    'Деликатная акцентная подсветка верхней области',
                  ),
                  value: appearance.ambientGradient,
                  onChanged: notifier.setAmbientGradient,
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text(
                    'Бейджи в углу плеера (Источник, BPM, Год)',
                  ),
                  value: appearance.showPlayerBadges,
                  onChanged: notifier.setShowPlayerBadges,
                ),
                SwitchListTile(
                  key: const Key('appearance-compact-mini-switch'),
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Ультра-компактный mini-player'),
                  subtitle: const Text(
                    'Уменьшенная высота нижней панели (52 px)',
                  ),
                  value: appearance.compactMiniPlayer,
                  onChanged: notifier.setCompactMiniPlayer,
                ),
              ],
            ),
          ),
        ),

        const SizedBox(height: 12),

        // 4. Geometry, Density, Scale & Motion
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const _SectionHeader(
                  icon: Icons.tune_rounded,
                  title: 'Геометрия, масштаб и анимации',
                  subtitle: 'Точная подстройка плотности, радиусов и плавности',
                ),
                const SizedBox(height: 12),
                SegmentedButton<UiScalePreset>(
                  key: const Key('appearance-scale-selector'),
                  showSelectedIcon: false,
                  segments: [
                    for (final preset in UiScalePreset.values)
                      ButtonSegment<UiScalePreset>(
                        value: preset,
                        label: Text(preset.label),
                      ),
                  ],
                  selected: {appearance.uiScale},
                  onSelectionChanged: (sel) => notifier.setUiScale(sel.first),
                ),
                const SizedBox(height: 10),
                Text(
                  'Плотность элементов',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final d in UiDensity.values)
                      ChoiceChip(
                        label: Text(d.label),
                        selected: appearance.density == d,
                        onSelected: (_) => notifier.setDensity(d),
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                _LabeledSlider(
                  label: 'Точный масштаб текста',
                  valueText: '${(appearance.uiScaleFactor * 100).round()}%',
                  value: appearance.uiScaleFactor,
                  min: 0.80,
                  max: 1.18,
                  divisions: 19,
                  onChanged: notifier.setUiScaleFactor,
                ),
                _LabeledSlider(
                  label: 'Скругление карточек',
                  valueText: '${appearance.cardRadius.round()} px',
                  value: appearance.cardRadius,
                  min: 4,
                  max: 24,
                  divisions: 20,
                  onChanged: notifier.setCardRadius,
                ),
                _LabeledSlider(
                  label: 'Скругление кнопок и чипов',
                  valueText: '${appearance.buttonRadius.round()} px',
                  value: appearance.buttonRadius,
                  min: 4,
                  max: 24,
                  divisions: 20,
                  onChanged: notifier.setButtonRadius,
                ),
                _LabeledSlider(
                  label: 'Контраст рамок карточек',
                  valueText: '${(appearance.borderOpacity * 100).round()}%',
                  value: appearance.borderOpacity,
                  min: 0.0,
                  max: 1.0,
                  divisions: 20,
                  onChanged: notifier.setBorderOpacity,
                ),
                _LabeledSlider(
                  label: 'Ширина боковой панели (ПК)',
                  valueText: '${appearance.sidebarWidth.round()} px',
                  value: appearance.sidebarWidth,
                  min: 148,
                  max: 236,
                  divisions: 22,
                  onChanged: notifier.setSidebarWidth,
                ),
                _LabeledSlider(
                  label: 'Свечение и Glow-эффекты',
                  valueText: '${(appearance.glowIntensity * 100).round()}%',
                  value: appearance.glowIntensity,
                  min: 0.0,
                  max: 1.6,
                  divisions: 16,
                  onChanged: notifier.setGlowIntensity,
                ),
                const SizedBox(height: 6),
                Text(
                  'Скорость анимаций',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final entry in const [
                      (0.0, 'Выкл'),
                      (0.6, 'Быстрые'),
                      (1.0, 'Плавные'),
                      (1.5, 'Киношные'),
                    ])
                      ChoiceChip(
                        label: Text(entry.$2),
                        selected:
                            (appearance.animationScale - entry.$1).abs() < 0.15,
                        onSelected: (_) => notifier.setAnimationScale(entry.$1),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        const InterfaceTuningControls(),
      ],
    );
  }
}

class _LiveThemePreviewBanner extends StatelessWidget {
  const _LiveThemePreviewBanner({
    required this.appearance,
    required this.tokens,
  });

  final AppearanceSettings appearance;
  final DesignTokens tokens;

  @override
  Widget build(BuildContext context) {
    final coverRadius = switch (appearance.coverShape) {
      CoverArtShape.circle => 999.0,
      CoverArtShape.square => 4.0,
      CoverArtShape.rounded => 14.0,
    };

    return AnimatedContainer(
      duration: const Duration(milliseconds: 220),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(appearance.cardRadius),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            tokens.accent.withValues(alpha: 0.16),
            tokens.surface,
            tokens.accentSecondary.withValues(alpha: 0.10),
          ],
        ),
        border: Border.all(
          color: tokens.borderSubtle.withValues(
            alpha: appearance.borderOpacity,
          ),
        ),
      ),
      child: Row(
        children: [
          Stack(
            alignment: Alignment.center,
            children: [
              Container(
                width: 60,
                height: 60,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: tokens.accent.withValues(
                      alpha: (0.65 * appearance.glowIntensity).clamp(0.1, 0.9),
                    ),
                    width: 2,
                  ),
                  boxShadow: appearance.glowIntensity > 0.05
                      ? [
                          BoxShadow(
                            color: tokens.accent.withValues(
                              alpha: (0.28 * appearance.glowIntensity).clamp(
                                0.0,
                                0.5,
                              ),
                            ),
                            blurRadius: 16 * appearance.glowIntensity,
                          ),
                        ]
                      : const [],
                ),
              ),
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: tokens.surfaceElevated,
                  borderRadius: BorderRadius.circular(coverRadius),
                  border: Border.all(color: tokens.borderSubtle),
                ),
                child: const Center(child: OpenDeckLogo(size: 30)),
              ),
            ],
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Предпросмотр стиля в реальном времени',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 3),
                Text(
                  '${appearance.coverShape.label} • '
                  '${(appearance.uiScaleFactor * 100).round()}% • '
                  'R=${appearance.cardRadius.round()}px',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: tokens.accent.withValues(alpha: 0.18),
              borderRadius: BorderRadius.circular(appearance.buttonRadius),
              border: Border.all(color: tokens.accent.withValues(alpha: 0.7)),
            ),
            child: Text(
              'Акцент',
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: tokens.accent,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({
    required this.icon,
    required this.title,
    required this.subtitle,
    this.trailing,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 34,
          height: 34,
          decoration: BoxDecoration(
            color: tokens.accent.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(icon, size: 18, color: tokens.accent),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 1),
              Text(subtitle, style: Theme.of(context).textTheme.bodySmall),
            ],
          ),
        ),
        ?trailing,
      ],
    );
  }
}

class _VisualStyleCard extends StatelessWidget {
  const _VisualStyleCard({
    required this.style,
    required this.isActive,
    required this.onApply,
    this.onDelete,
  });

  final SavedUiStyle style;
  final bool isActive;
  final VoidCallback onApply;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final s = style.settings;
    final bg =
        s.customCanvasColor ??
        (s.mode == AppThemeMode.amoled
            ? const Color(0xFF000000)
            : const Color(0xFF0C0E14));
    final surf =
        s.customSurfaceColor ??
        (s.mode == AppThemeMode.amoled
            ? const Color(0xFF0C0E14)
            : const Color(0xFF161923));

    return InkWell(
      key: Key('saved-style-${style.id}'),
      onTap: onApply,
      borderRadius: BorderRadius.circular(12),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        width: 146,
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: isActive ? s.accentColor : tokens.borderSubtle,
            width: isActive ? 2 : 1,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Mini UI bar preview
            Container(
              height: 26,
              padding: const EdgeInsets.symmetric(horizontal: 6),
              decoration: BoxDecoration(
                color: surf,
                borderRadius: BorderRadius.circular(7),
              ),
              child: Row(
                children: [
                  Container(
                    width: 12,
                    height: 12,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: LinearGradient(
                        colors: [s.accentColor, s.secondaryColor],
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Container(
                      height: 4,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(999),
                        gradient: LinearGradient(
                          colors: [s.accentColor, s.secondaryColor],
                        ),
                      ),
                    ),
                  ),
                  if (onDelete != null) ...[
                    const SizedBox(width: 4),
                    InkWell(
                      onTap: onDelete,
                      child: const Icon(
                        Icons.close_rounded,
                        size: 13,
                        color: Color(0xFF94A3B8),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 7),
            Text(
              style.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: isActive ? s.accentColor : tokens.textPrimary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LabeledSlider extends StatelessWidget {
  const _LabeledSlider({
    required this.label,
    required this.valueText,
    required this.value,
    required this.min,
    required this.max,
    required this.divisions,
    required this.onChanged,
  });

  final String label;
  final String valueText;
  final double value;
  final double min;
  final double max;
  final int divisions;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(label, style: Theme.of(context).textTheme.bodySmall),
            ),
            Text(
              valueText,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                fontWeight: FontWeight.w600,
                color: context.tokens.textPrimary,
              ),
            ),
          ],
        ),
        Slider(
          value: value.clamp(min, max),
          min: min,
          max: max,
          divisions: divisions,
          onChanged: onChanged,
        ),
      ],
    );
  }
}

class _ColorSlotButton extends StatelessWidget {
  const _ColorSlotButton({
    super.key,
    required this.label,
    required this.color,
    required this.onTap,
  });

  final String label;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: BoxDecoration(
          color: tokens.surfaceElevated,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: tokens.borderSubtle),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 16,
              height: 16,
              decoration: BoxDecoration(
                color: color,
                borderRadius: BorderRadius.circular(5),
                border: Border.all(color: Colors.white.withValues(alpha: 0.3)),
              ),
            ),
            const SizedBox(width: 7),
            Text(label, style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(width: 6),
            Text(
              colorToHex(color),
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(fontFamily: 'Consolas', fontSize: 10.5),
            ),
          ],
        ),
      ),
    );
  }
}

class _AccentPresetChip extends StatelessWidget {
  const _AccentPresetChip({
    required this.preset,
    required this.selected,
    required this.onTap,
  });

  final AccentPreset preset;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return InkWell(
      key: Key('accent-preset-${preset.id}'),
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 170),
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
        decoration: BoxDecoration(
          color: selected
              ? preset.primary.withValues(alpha: 0.14)
              : tokens.surfaceElevated,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: selected ? preset.primary : tokens.borderSubtle,
            width: selected ? 1.6 : 1,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 16,
              height: 16,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: LinearGradient(
                  colors: [preset.primary, preset.secondary],
                ),
              ),
              child: AnimatedIconPop(
                child: selected
                    ? const Icon(
                        Icons.check_rounded,
                        key: ValueKey<bool>(true),
                        size: 12,
                        color: Color(0xFF0E0F12),
                      )
                    : const SizedBox.shrink(key: ValueKey<bool>(false)),
              ),
            ),
            const SizedBox(width: 7),
            Text(
              preset.name,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: selected ? tokens.textPrimary : tokens.textSecondary,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StyleNameDialog extends StatefulWidget {
  const _StyleNameDialog();

  @override
  State<_StyleNameDialog> createState() => _StyleNameDialogState();
}

class _StyleNameDialogState extends State<_StyleNameDialog> {
  final TextEditingController _ctrl = TextEditingController();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Сохранить стиль'),
      content: TextField(
        key: const Key('save-style-name-field'),
        controller: _ctrl,
        autofocus: true,
        decoration: const InputDecoration(
          labelText: 'Название стиля',
          hintText: 'Например: Мой Неон',
          border: OutlineInputBorder(),
        ),
        onSubmitted: (v) => Navigator.of(context).pop(v),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(null),
          child: const Text('Отмена'),
        ),
        FilledButton(
          key: const Key('save-style-confirm-btn'),
          onPressed: () => Navigator.of(context).pop(_ctrl.text),
          child: const Text('Сохранить'),
        ),
      ],
    );
  }
}

class _ImportStyleDialog extends StatefulWidget {
  const _ImportStyleDialog();

  @override
  State<_ImportStyleDialog> createState() => _ImportStyleDialogState();
}

class _ImportStyleDialogState extends State<_ImportStyleDialog> {
  final TextEditingController _ctrl = TextEditingController();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Загрузить стиль (JSON)'),
      content: SizedBox(
        width: 420,
        child: TextField(
          key: const Key('import-style-field'),
          controller: _ctrl,
          maxLines: 6,
          decoration: const InputDecoration(
            labelText: 'Вставьте JSON стиля или путь к .json файлу',
            border: OutlineInputBorder(),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(null),
          child: const Text('Отмена'),
        ),
        FilledButton(
          key: const Key('import-style-confirm-btn'),
          onPressed: () => Navigator.of(context).pop(_ctrl.text),
          child: const Text('Применить'),
        ),
      ],
    );
  }
}
