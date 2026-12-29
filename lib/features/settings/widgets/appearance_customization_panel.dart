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

/// Streamlined, One UI / Apple-inspired customization menu:
/// - Unified live mini-app preview hero + Studio launcher
/// - Swipeable horizontal style gallery with compact Save/Export/Import row
/// - Clean accent swatch row & HSV color-wheel role chips
/// - Directly accessible UI scale/density & layout controls
/// - Collapsible fine-tuning groups for player/geometry sliders
class AppearanceCustomizationPanel extends ConsumerStatefulWidget {
  const AppearanceCustomizationPanel({super.key});

  @override
  ConsumerState<AppearanceCustomizationPanel> createState() =>
      _AppearanceCustomizationPanelState();
}

class _AppearanceCustomizationPanelState
    extends ConsumerState<AppearanceCustomizationPanel> {
  final ScrollController _stylesScrollCtrl = ScrollController();
  String? _styleStatus;

  @override
  void dispose() {
    _stylesScrollCtrl.dispose();
    super.dispose();
  }

  Future<void> _openSaveStyleDialog(AppearanceSettings current) async {
    final name = await showDialog<String?>(
      context: context,
      builder: (_) => const _StyleNameDialog(),
    );
    if (name == null || name.trim().isEmpty || !mounted) return;
    ref.read(savedStylesProvider.notifier).saveStyle(name, current);
    ref.read(appLogHubProvider).info('Theme', 'Сохранён стиль: $name');
    if (_stylesScrollCtrl.hasClients) {
      _stylesScrollCtrl.animateTo(
        0,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
      );
    }
    if (mounted) {
      setState(
        () => _styleStatus = 'Стиль «${name.trim()}» сохранён в галерею.',
      );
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
    if (raw == null || raw.trim().isEmpty || !mounted) return;

    var payload = raw.trim();
    if (!payload.startsWith('{')) {
      try {
        final file = File(payload);
        if (await file.exists()) {
          payload = await file.readAsString();
        }
      } catch (_) {}
    }
    if (!mounted) return;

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
    final displayStyles = <SavedUiStyle>[
      ...savedStyles.where((s) => !s.isBuiltIn).toList().reversed,
      ...savedStyles.where((s) => s.isBuiltIn),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 1. Unified Live Mini-App Preview + Studio Launcher
        _CustomizationHeroCard(
          appearance: appearance,
          tokens: tokens,
          onOpenStudio: () => openAppearanceStudioWindow(context),
        ),
        const SizedBox(height: 12),

        // 2. Horizontal Swipeable Style Gallery + Compact Action Row
        Card(
          key: const Key('appearance-styles-card'),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _SectionHeader(
                  icon: Icons.auto_awesome_rounded,
                  title: 'Галерея стилей',
                  subtitle: '${savedStyles.length} готовых и сохранённых тем',
                  trailing: TextButton.icon(
                    key: const Key('appearance-reset-btn'),
                    onPressed: () {
                      notifier.resetDefaults();
                      setState(
                        () => _styleStatus = 'Возвращён стиль OpenDeck Неон.',
                      );
                    },
                    icon: const Icon(Icons.restart_alt_rounded, size: 16),
                    label: const Text('Сброс'),
                  ),
                ),
                const SizedBox(height: 10),
                SizedBox(
                  height: 88,
                  child: ListView.separated(
                    controller: _stylesScrollCtrl,
                    scrollDirection: Axis.horizontal,
                    itemCount: displayStyles.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 8),
                    itemBuilder: (context, index) {
                      final style = displayStyles[index];
                      final isActive =
                          style.settings.accentColor ==
                              appearance.accentColor &&
                          style.settings.mode == appearance.mode &&
                          style.settings.customCanvasColor ==
                              appearance.customCanvasColor &&
                          style.settings.backgroundStyle ==
                              appearance.backgroundStyle;
                      return _VisualStyleCard(
                        style: style,
                        isActive: isActive,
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
                      );
                    },
                  ),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    FilledButton.tonalIcon(
                      key: const Key('appearance-save-style-btn'),
                      onPressed: () => _openSaveStyleDialog(appearance),
                      icon: const Icon(Icons.bookmark_add_outlined, size: 16),
                      label: const Text('Сохранить'),
                    ),
                    OutlinedButton.icon(
                      key: const Key('appearance-export-style-btn'),
                      onPressed: () => _exportStyleJson(appearance),
                      icon: const Icon(Icons.ios_share_rounded, size: 15),
                      label: const Text('Экспорт JSON'),
                    ),
                    OutlinedButton.icon(
                      key: const Key('appearance-import-style-btn'),
                      onPressed: _openImportStyleDialog,
                      icon: const Icon(Icons.file_download_outlined, size: 15),
                      label: const Text('Импорт JSON'),
                    ),
                  ],
                ),
                if (_styleStatus != null) ...[
                  const SizedBox(height: 8),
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

        // 3. Sleek Color Palette + Circular HSV Color Wheel Slots
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const _SectionHeader(
                  icon: Icons.palette_outlined,
                  title: 'Цветовая палитра',
                  subtitle: 'Акцентные градиенты и ручная настройка по кругу HSV',
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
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
                const SizedBox(height: 12),
                Text(
                  'Тонкая настройка цветов',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: tokens.textPrimary,
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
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
                      label: 'Доп.',
                      color: tokens.accentSecondary,
                      onTap: () => _pickColor(
                        title: 'Дополнительный акцент',
                        initial: tokens.accentSecondary,
                        onPicked: (c) => notifier.setCustomColors(secondary: c),
                      ),
                    ),
                    _ColorSlotButton(
                      key: const Key('color-slot-canvas'),
                      label: 'Фон',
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

        // 4. Quick Ergonomics: UI Scale, Density & Animation Speed
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const _SectionHeader(
                  icon: Icons.text_fields_rounded,
                  title: 'Масштаб и плавность',
                  subtitle: 'Размер элементов, плотность списков и анимации',
                ),
                const SizedBox(height: 10),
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
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    for (final d in UiDensity.values)
                      ChoiceChip(
                        visualDensity: VisualDensity.compact,
                        label: Text(d.label),
                        selected: appearance.density == d,
                        onSelected: (_) => notifier.setDensity(d),
                      ),
                    Container(
                      width: 1,
                      height: 18,
                      margin: const EdgeInsets.symmetric(horizontal: 2),
                      color: tokens.borderSubtle,
                    ),
                    for (final entry in const [
                      (0.0, 'Без анимаций'),
                      (0.6, 'Быстрые'),
                      (1.0, 'Плавные'),
                      (1.5, 'Кино'),
                    ])
                      ChoiceChip(
                        visualDensity: VisualDensity.compact,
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

        // 5. Atmosphere & Layout Controls (directly accessible)
        const InterfaceTuningControls(),
        const SizedBox(height: 12),

        // 6. Collapsible Fine-Tuning Groups (keeps Settings clean & short!)
        Card(
          clipBehavior: Clip.antiAlias,
          child: Theme(
            data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
            child: ExpansionTile(
              key: const Key('appearance-expand-player'),
              leading: Icon(Icons.album_outlined, color: tokens.accent),
              title: const Text(
                'Плеер и обложка',
                style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
              ),
              subtitle: Text(
                '${appearance.coverShape.label} • ${appearance.coverSize.round()} px • мини-плеер ${appearance.miniPlayerHeight.round()} px',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
              children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: Wrap(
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
                ),
                const SizedBox(height: 8),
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
                  value: appearance.ambientGradient,
                  onChanged: notifier.setAmbientGradient,
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Бейджи источника, BPM и года'),
                  value: appearance.showPlayerBadges,
                  onChanged: notifier.setShowPlayerBadges,
                ),
                SwitchListTile(
                  key: const Key('appearance-compact-mini-switch'),
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Ультра-компактный mini-player (52 px)'),
                  value: appearance.compactMiniPlayer,
                  onChanged: notifier.setCompactMiniPlayer,
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Показывать #теги под треками в медиатеке'),
                  value: appearance.showTrackTags,
                  onChanged: notifier.setShowTrackTags,
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),
        Card(
          clipBehavior: Clip.antiAlias,
          child: Theme(
            data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
            child: ExpansionTile(
              key: const Key('appearance-expand-geometry'),
              leading: Icon(Icons.tune_rounded, color: tokens.accent),
              title: const Text(
                'Точная геометрия и свечение',
                style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
              ),
              subtitle: Text(
                'R=${appearance.cardRadius.round()}px • рамки ${(appearance.borderOpacity * 100).round()}% • свечение ${(appearance.glowIntensity * 100).round()}%',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
              children: [
                _LabeledSlider(
                  label: 'Точный масштаб текста',
                  valueText: '${(appearance.uiScaleFactor * 100).round()}%',
                  value: appearance.uiScaleFactor,
                  min: 0.80,
                  max: 1.20,
                  divisions: 20,
                  onChanged: notifier.setUiScaleFactor,
                ),
                _LabeledSlider(
                  label: 'Скругление карточек',
                  valueText: '${appearance.cardRadius.round()} px',
                  value: appearance.cardRadius,
                  min: 0,
                  max: 28,
                  divisions: 28,
                  onChanged: notifier.setCardRadius,
                ),
                _LabeledSlider(
                  label: 'Скругление кнопок и чипов',
                  valueText: '${appearance.buttonRadius.round()} px',
                  value: appearance.buttonRadius,
                  min: 0,
                  max: 24,
                  divisions: 24,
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
                  max: 244,
                  divisions: 24,
                  onChanged: notifier.setSidebarWidth,
                ),
                _LabeledSlider(
                  label: 'Свечение и Glow-эффекты',
                  valueText: '${(appearance.glowIntensity * 100).round()}%',
                  value: appearance.glowIntensity,
                  min: 0.0,
                  max: 1.8,
                  divisions: 18,
                  onChanged: notifier.setGlowIntensity,
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _CustomizationHeroCard extends StatelessWidget {
  const _CustomizationHeroCard({
    required this.appearance,
    required this.tokens,
    required this.onOpenStudio,
  });

  final AppearanceSettings appearance;
  final DesignTokens tokens;
  final VoidCallback onOpenStudio;

  @override
  Widget build(BuildContext context) {
    final coverRadius = switch (appearance.coverShape) {
      CoverArtShape.circle => 999.0,
      CoverArtShape.square => 5.0,
      CoverArtShape.rounded => 12.0,
    };
    final activePresetName = appearance.accentId == 'custom'
        ? 'OpenDeck Неон'
        : AccentPreset.presets
              .where((p) => p.id == appearance.accentId)
              .map((p) => p.name)
              .firstOrNull ??
          'Свой цвет';
    final animMs = (190 * appearance.animationScale).round().clamp(0, 320);

    return AnimatedContainer(
      duration: Duration(milliseconds: animMs),
      curve: Curves.easeOutCubic,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(appearance.cardRadius.clamp(12, 24)),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            tokens.accent.withValues(alpha: 0.22),
            tokens.surface,
            tokens.accentSecondary.withValues(alpha: 0.14),
          ],
        ),
        border: Border.all(
          color: tokens.accent.withValues(alpha: 0.42),
          width: appearance.borderWidth,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LayoutBuilder(
            builder: (context, box) {
              final narrow = box.maxWidth < 430;
              final header = Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: tokens.accent.withValues(alpha: 0.20),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(
                      Icons.auto_fix_high_rounded,
                      color: tokens.accent,
                      size: 20,
                    ),
                  ),
                  const SizedBox(width: 11),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Студия оформления',
                          style: Theme.of(context).textTheme.titleMedium
                              ?.copyWith(fontWeight: FontWeight.w800),
                        ),
                        Text(
                          '$activePresetName • ${appearance.backgroundStyle.label} • ${appearance.surfaceStyle.label}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                ],
              );
              final button = FilledButton.icon(
                key: const Key('open-appearance-studio-btn'),
                onPressed: onOpenStudio,
                icon: const Icon(Icons.open_in_new_rounded, size: 16),
                label: const Text('Открыть редактор'),
              );
              if (narrow) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [header, const SizedBox(height: 10), button],
                );
              }
              return Row(
                children: [
                  Expanded(child: header),
                  const SizedBox(width: 10),
                  button,
                ],
              );
            },
          ),
          const SizedBox(height: 12),
          // Live mini-app frame preview
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
            decoration: BoxDecoration(
              color: appearance.surfaceStyle == AppSurfaceStyle.outline
                  ? tokens.canvas.withValues(alpha: 0.72)
                  : tokens.surfaceElevated.withValues(
                      alpha: appearance.surfaceStyle == AppSurfaceStyle.glass
                          ? 0.78
                          : 0.96,
                    ),
              borderRadius: BorderRadius.circular(
                appearance.miniPlayerStyle == MiniPlayerStyle.floating
                    ? (appearance.cardRadius * 0.85).clamp(10, 22)
                    : 6,
              ),
              border: Border.all(
                color: appearance.surfaceStyle == AppSurfaceStyle.outline
                    ? tokens.accent.withValues(alpha: 0.45)
                    : tokens.borderSubtle.withValues(
                        alpha: appearance.borderOpacity,
                      ),
              ),
            ),
            child: Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [tokens.accent, tokens.accentSecondary],
                    ),
                    borderRadius: BorderRadius.circular(coverRadius),
                  ),
                  child: const Center(child: OpenDeckLogo(size: 26)),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Midnight Synthwave',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: tokens.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'R=${appearance.cardRadius.round()}px • ${(appearance.uiScaleFactor * 100).round()}% • ${appearance.miniPlayerStyle.label}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 10.5,
                          color: tokens.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(
                    color: tokens.accent,
                    borderRadius: BorderRadius.circular(
                      appearance.buttonRadius.clamp(6, 999),
                    ),
                  ),
                  child: const Icon(
                    Icons.play_arrow_rounded,
                    size: 18,
                    color: Color(0xFF0E0F12),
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
          width: 32,
          height: 32,
          decoration: BoxDecoration(
            color: tokens.accent.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(10),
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
                style: Theme.of(context).textTheme.titleMedium
                    ?.copyWith(fontWeight: FontWeight.w700),
              ),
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
    final bg = s.customCanvasColor ?? const Color(0xFF0C0E14);
    final surf = s.customSurfaceColor ?? const Color(0xFF161923);

    return Material(
      color: Colors.transparent,
      child: InkWell(
        key: Key('saved-style-${style.id}'),
        onTap: onApply,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          width: 148,
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: isActive ? s.accentColor : tokens.borderSubtle,
              width: isActive ? 2 : 1,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Container(
                height: 30,
                padding: const EdgeInsets.symmetric(horizontal: 7),
                decoration: BoxDecoration(
                  color: surf,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  children: [
                    Container(
                      width: 13,
                      height: 13,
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
                    if (isActive) ...[
                      const SizedBox(width: 5),
                      Icon(
                        Icons.check_circle_rounded,
                        size: 14,
                        color: s.accentColor,
                      ),
                    ] else if (onDelete != null) ...[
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
              Text(
                style.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: isActive ? s.accentColor : tokens.textPrimary,
                ),
              ),
            ],
          ),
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
                fontWeight: FontWeight.w700,
                color: context.tokens.accent,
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
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(11),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
          decoration: BoxDecoration(
            color: tokens.surfaceElevated,
            borderRadius: BorderRadius.circular(11),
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
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white.withValues(alpha: 0.35)),
                ),
              ),
              const SizedBox(width: 6),
              Text(
                label,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: tokens.textPrimary,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(width: 5),
              Text(
                colorToHex(color),
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  fontFamily: 'Consolas',
                  fontSize: 10,
                ),
              ),
            ],
          ),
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
    return Material(
      color: Colors.transparent,
      child: InkWell(
        key: Key('accent-preset-${preset.id}'),
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: selected
                ? preset.primary.withValues(alpha: 0.16)
                : tokens.surfaceElevated,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: selected ? preset.primary : tokens.borderSubtle,
              width: selected ? 1.5 : 1,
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
                          size: 11,
                          color: Color(0xFF0E0F12),
                        )
                      : const SizedBox.shrink(key: ValueKey<bool>(false)),
                ),
              ),
              const SizedBox(width: 6),
              Text(
                preset.name,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: selected ? tokens.textPrimary : tokens.textSecondary,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                ),
              ),
            ],
          ),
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
