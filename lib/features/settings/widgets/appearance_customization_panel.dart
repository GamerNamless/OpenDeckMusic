import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import '../../../core/logging/app_logger.dart';
import '../../../core/theme/app_theme.dart';
import '../../../shared/widgets/smooth_animations.dart';

/// Complete "Внешний вид" customization studio:
/// - Named Saved Styles gallery (built-in + user-saved)
/// - Save / Load / Export JSON / Import JSON (clipboard or file)
/// - Full custom RGB/Hex color pickers for Accent, Secondary, Canvas, Surface, Border, Text
/// - Continuous UI Scale, Card Radius, Button Radius, Sidebar Width, Glow Intensity, Animation Speed
/// - FFT visualizer style (Bars / Mirror / Dots) & bar count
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
      setState(() => _styleStatus = 'Стиль «$name» сохранён в пресеты.');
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
            ? 'JSON скопирован в буфер и сохранён в $savedFile'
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
            : 'Не удалось прочитать JSON стиля. Проверьте формат или путь к файлу.';
      });
    }
  }

  Future<void> _pickColor({
    required String title,
    required Color initial,
    required ValueChanged<Color> onPicked,
  }) async {
    final chosen = await showDialog<Color?>(
      context: context,
      builder: (_) => _ColorPickerDialog(title: title, initial: initial),
    );
    if (chosen != null) {
      onPicked(chosen);
    }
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
        // 1. Saved Styles Gallery + Save / Load / Export / Import
        Card(
          key: const Key('appearance-styles-card'),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.style_rounded, color: tokens.accent, size: 20),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Стили оформления (сохранить / загрузить)',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                    TextButton(
                      key: const Key('appearance-reset-btn'),
                      onPressed: () {
                        notifier.resetDefaults();
                        setState(() => _styleStatus = 'Сброшено к стандартному стилю.');
                      },
                      child: const Text('Сбросить'),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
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
                  const SizedBox(height: 8),
                  Text(
                    _styleStatus!,
                    key: const Key('appearance-style-status'),
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: tokens.accentSecondary,
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final style in savedStyles)
                      _SavedStyleChip(
                        style: style,
                        onApply: () {
                          notifier.applySettings(style.settings);
                          setState(
                            () => _styleStatus = 'Применён стиль «${style.name}».',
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
              ],
            ),
          ),
        ),

        const SizedBox(height: 12),

        // 2. Colors & Base Palette
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Тема интерфейса',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 6),
                Text(
                  'Настройте любой элемент палитры вручную или выберите готовый акцент.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: 10),
                SegmentedButton<AppThemeMode>(
                  segments: [
                    for (final mode in AppThemeMode.values)
                      ButtonSegment<AppThemeMode>(
                        value: mode,
                        label: Text(mode.label),
                        icon: Icon(
                          mode == AppThemeMode.dark
                              ? Icons.dark_mode_outlined
                              : Icons.contrast_rounded,
                        ),
                      ),
                  ],
                  selected: {appearance.mode},
                  onSelectionChanged: (sel) => notifier.setMode(sel.first),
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
                          ref.read(appLogHubProvider).info(
                            'Theme',
                            'Выбрана палитра: ${preset.name}',
                          );
                        },
                      ),
                  ],
                ),
                const SizedBox(height: 14),
                Text(
                  'Точная настройка каждого цвета',
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontSize: 13,
                  ),
                ),
                const SizedBox(height: 8),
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
                        title: 'Поверхность карточек (Surface)',
                        initial: tokens.surface,
                        onPicked: (c) => notifier.setCustomColors(surface: c),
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
                  ],
                ),
              ],
            ),
          ),
        ),

        const SizedBox(height: 12),

        // 3. Geometry, Scale, Glow, Animations & FFT
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Геометрия, масштаб и анимации',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 10),
                SegmentedButton<UiScalePreset>(
                  key: const Key('appearance-scale-selector'),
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
                const SizedBox(height: 8),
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
                  label: 'Ширина боковой панели (ПК)',
                  valueText: '${appearance.sidebarWidth.round()} px',
                  value: appearance.sidebarWidth,
                  min: 148,
                  max: 236,
                  divisions: 22,
                  onChanged: notifier.setSidebarWidth,
                ),
                _LabeledSlider(
                  label: 'Свечение и контраст наведения (Glow)',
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
                        selected: (appearance.animationScale - entry.$1).abs() < 0.15,
                        onSelected: (_) => notifier.setAnimationScale(entry.$1),
                      ),
                  ],
                ),
                const Divider(height: 20),
                SwitchListTile(
                  key: const Key('appearance-fft-switch'),
                  contentPadding: EdgeInsets.zero,
                  title: const Text('FFT-визуализация в плеере'),
                  subtitle: const Text('Спектр 60 FPS через Rust DSP'),
                  value: appearance.showFftVisualizer,
                  onChanged: notifier.setShowFftVisualizer,
                ),
                if (appearance.showFftVisualizer) ...[
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final style in FftVisualizerStyle.values)
                        ChoiceChip(
                          key: Key('fft-style-${style.name}'),
                          label: Text(style.label),
                          selected: appearance.fftStyle == style,
                          onSelected: (_) => notifier.setFftStyle(style),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                ],
                SwitchListTile(
                  key: const Key('appearance-compact-mini-switch'),
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Ультра-компактный mini-player'),
                  subtitle: const Text('Уменьшенная высота нижней панели (52 px)'),
                  value: appearance.compactMiniPlayer,
                  onChanged: notifier.setCompactMiniPlayer,
                ),
              ],
            ),
          ),
        ),
      ],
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
                border: Border.all(
                  color: Colors.white.withValues(alpha: 0.3),
                ),
              ),
            ),
            const SizedBox(width: 7),
            Text(label, style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(width: 6),
            Text(
              colorToHex(color),
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                fontFamily: 'Consolas',
                fontSize: 10.5,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SavedStyleChip extends StatelessWidget {
  const _SavedStyleChip({
    required this.style,
    required this.onApply,
    this.onDelete,
  });

  final SavedUiStyle style;
  final VoidCallback onApply;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return InkWell(
      key: Key('saved-style-${style.id}'),
      onTap: onApply,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: tokens.surfaceElevated,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: tokens.borderSubtle),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 14,
              height: 14,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: LinearGradient(
                  colors: [
                    style.settings.accentColor,
                    style.settings.secondaryColor,
                  ],
                ),
              ),
            ),
            const SizedBox(width: 7),
            Text(
              style.name,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: tokens.textPrimary,
                fontWeight: FontWeight.w500,
              ),
            ),
            if (onDelete != null) ...[
              const SizedBox(width: 4),
              InkWell(
                onTap: onDelete,
                child: Icon(
                  Icons.close_rounded,
                  size: 14,
                  color: tokens.textSecondary,
                ),
              ),
            ],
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
          color: tokens.surfaceElevated,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: selected ? preset.primary : tokens.borderSubtle,
            width: selected ? 2 : 1,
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

class _ColorPickerDialog extends StatefulWidget {
  const _ColorPickerDialog({required this.title, required this.initial});

  final String title;
  final Color initial;

  @override
  State<_ColorPickerDialog> createState() => _ColorPickerDialogState();
}

class _ColorPickerDialogState extends State<_ColorPickerDialog> {
  late int _r;
  late int _g;
  late int _b;
  late final TextEditingController _hexCtrl;

  static const _swatches = <Color>[
    Color(0xFFFFD646),
    Color(0xFF1ED760),
    Color(0xFF8B5CF6),
    Color(0xFF3B82F6),
    Color(0xFF06B6D4),
    Color(0xFF34D399),
    Color(0xFFF472B6),
    Color(0xFFFF5A6E),
    Color(0xFFFF9F43),
    Color(0xFF38BDF8),
    Color(0xFF000000),
    Color(0xFF0E0F12),
    Color(0xFF12141D),
    Color(0xFF16181D),
    Color(0xFF1E2233),
    Color(0xFF282C36),
    Color(0xFF9BA1AE),
    Color(0xFFF5F6F8),
  ];

  @override
  void initState() {
    super.initState();
    _r = (widget.initial.r * 255).round().clamp(0, 255);
    _g = (widget.initial.g * 255).round().clamp(0, 255);
    _b = (widget.initial.b * 255).round().clamp(0, 255);
    _hexCtrl = TextEditingController(text: colorToHex(_currentColor));
  }

  @override
  void dispose() {
    _hexCtrl.dispose();
    super.dispose();
  }

  Color get _currentColor => Color.fromARGB(255, _r, _g, _b);

  void _setColor(Color c) {
    setState(() {
      _r = (c.r * 255).round().clamp(0, 255);
      _g = (c.g * 255).round().clamp(0, 255);
      _b = (c.b * 255).round().clamp(0, 255);
      _hexCtrl.text = colorToHex(_currentColor);
    });
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: SizedBox(
        width: 360,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: _currentColor,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.3),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextField(
                      controller: _hexCtrl,
                      decoration: const InputDecoration(
                        labelText: 'HEX-код (#RRGGBB)',
                        border: OutlineInputBorder(),
                      ),
                      onChanged: (v) {
                        final parsed = tryParseHexColor(v);
                        if (parsed != null) {
                          setState(() {
                            _r = (parsed.r * 255).round().clamp(0, 255);
                            _g = (parsed.g * 255).round().clamp(0, 255);
                            _b = (parsed.b * 255).round().clamp(0, 255);
                          });
                        }
                      },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final sw in _swatches)
                    InkWell(
                      onTap: () => _setColor(sw),
                      borderRadius: BorderRadius.circular(8),
                      child: Container(
                        width: 26,
                        height: 26,
                        decoration: BoxDecoration(
                          color: sw,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.25),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              Slider(
                value: _r.toDouble(),
                min: 0,
                max: 255,
                activeColor: Colors.redAccent,
                onChanged: (v) {
                  setState(() {
                    _r = v.round();
                    _hexCtrl.text = colorToHex(_currentColor);
                  });
                },
              ),
              Slider(
                value: _g.toDouble(),
                min: 0,
                max: 255,
                activeColor: Colors.greenAccent,
                onChanged: (v) {
                  setState(() {
                    _g = v.round();
                    _hexCtrl.text = colorToHex(_currentColor);
                  });
                },
              ),
              Slider(
                value: _b.toDouble(),
                min: 0,
                max: 255,
                activeColor: Colors.lightBlueAccent,
                onChanged: (v) {
                  setState(() {
                    _b = v.round();
                    _hexCtrl.text = colorToHex(_currentColor);
                  });
                },
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(null),
          child: const Text('Отмена'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_currentColor),
          child: const Text('Применить'),
        ),
      ],
    );
  }
}
