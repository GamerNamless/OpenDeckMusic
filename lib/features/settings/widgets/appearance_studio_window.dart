import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import '../../../core/logging/app_logger.dart';
import '../../../core/theme/app_theme.dart';
import '../../../shared/widgets/opendeck_logo.dart';
import '../../../shared/widgets/smooth_animations.dart';
import 'color_wheel_picker.dart';
import 'interface_tuning_controls.dart';

/// Opens the dedicated, spacious Appearance Studio in its own window/dialog
/// on Desktop (with split-screen live mini-app preview) or as a dedicated
/// full-screen studio page on Android/iOS.
Future<void> openAppearanceStudioWindow(BuildContext context) {
  final isWide = MediaQuery.sizeOf(context).width >= 820;
  if (isWide) {
    return showDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (_) => const Dialog(
        insetPadding: EdgeInsets.all(24),
        backgroundColor: Colors.transparent,
        child: _AppearanceStudioShell(isDialog: true),
      ),
    );
  }
  return Navigator.of(context, rootNavigator: true).push<void>(
    MaterialPageRoute<void>(
      fullscreenDialog: true,
      builder: (_) => const _AppearanceStudioShell(isDialog: false),
    ),
  );
}

class _AppearanceStudioShell extends ConsumerStatefulWidget {
  const _AppearanceStudioShell({required this.isDialog});

  final bool isDialog;

  @override
  ConsumerState<_AppearanceStudioShell> createState() =>
      _AppearanceStudioShellState();
}

class _AppearanceStudioShellState
    extends ConsumerState<_AppearanceStudioShell> {
  int _selectedTab = 0;
  String? _statusMessage;
  late final AppearanceSettings _initialSnapshot;
  late final String _initialSnapshotJson;

  static const _tabs = <SlidingTabItem>[
    SlidingTabItem(
      label: 'Стили',
      icon: Icons.auto_awesome_rounded,
      badgeText: '',
    ),
    SlidingTabItem(
      label: 'Палитра',
      icon: Icons.color_lens_outlined,
      badgeText: '',
    ),
    SlidingTabItem(
      label: 'Плеер',
      icon: Icons.album_outlined,
      badgeText: '',
    ),
    SlidingTabItem(
      label: 'Макет',
      icon: Icons.dashboard_customize_outlined,
      badgeText: '',
    ),
    SlidingTabItem(
      label: 'Шрифты',
      icon: Icons.text_fields_rounded,
      badgeText: '',
    ),
  ];

  @override
  void initState() {
    super.initState();
    _initialSnapshot = ref.read(appearanceProvider);
    _initialSnapshotJson = jsonEncode(_initialSnapshot.toJson());
  }

  Future<void> _saveCurrentStyle(AppearanceSettings current) async {
    final name = await showDialog<String?>(
      context: context,
      builder: (_) => const _StudioSaveStyleDialog(),
    );
    if (name == null || name.trim().isEmpty || !mounted) return;
    ref.read(savedStylesProvider.notifier).saveStyle(name, current);
    ref.read(appLogHubProvider).info('Theme', 'Сохранён стиль: $name');
    if (mounted) {
      setState(() => _statusMessage = 'Стиль «${name.trim()}» сохранён.');
    }
  }

  Future<void> _exportJson() async {
    final jsonStr = ref
        .read(appearanceProvider.notifier)
        .exportStyleJson(styleName: 'OpenDeck Studio Custom');
    await Clipboard.setData(ClipboardData(text: jsonStr));
    String? savedPath;
    try {
      final docs = await getApplicationDocumentsDirectory();
      final file = File(
        '${docs.path}${Platform.pathSeparator}opendeck_style_${DateTime.now().millisecondsSinceEpoch}.json',
      );
      await file.writeAsString(jsonStr, flush: true);
      savedPath = file.path;
    } catch (_) {}
    if (mounted) {
      setState(() {
        _statusMessage = savedPath != null
            ? 'JSON скопирован и сохранён: $savedPath'
            : 'JSON скопирован в буфер обмена.';
      });
    }
  }

  Future<void> _importJson() async {
    final raw = await showDialog<String?>(
      context: context,
      builder: (_) => const _StudioImportStyleDialog(),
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
        _statusMessage = ok
            ? 'Стиль загружен и применён!'
            : 'Не удалось разобрать JSON.';
      });
    }
  }

  Future<void> _pickColorWheel({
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
    final hasChanges = jsonEncode(appearance.toJson()) != _initialSnapshotJson;

    final tabsBar = Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: SizedBox(
          width: widget.isDialog ? 560 : 480,
          child: AnimatedSlidingTabs(
            items: _tabs,
            selectedIndex: _selectedTab,
            onSelected: (index) => setState(() => _selectedTab = index),
          ),
        ),
      ),
    );

    final activePage = SmoothEntrance(
      key: ValueKey<int>(_selectedTab),
      duration: const Duration(milliseconds: 170),
      slideY: 4,
      child: switch (_selectedTab) {
        0 => ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 18),
          children: [
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                for (final style in savedStyles)
                  _StudioStyleCard(
                    style: style,
                    isActive:
                        style.settings.accentColor == appearance.accentColor &&
                        style.settings.customCanvasColor ==
                            appearance.customCanvasColor &&
                        style.settings.backgroundStyle ==
                            appearance.backgroundStyle,
                    onApply: () {
                      notifier.applySettings(style.settings);
                      setState(
                        () =>
                            _statusMessage = 'Применён стиль «${style.name}».',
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
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  onPressed: () => _saveCurrentStyle(appearance),
                  icon: const Icon(Icons.bookmark_add_outlined, size: 17),
                  label: const Text('Сохранить стиль'),
                ),
                OutlinedButton.icon(
                  onPressed: _exportJson,
                  icon: const Icon(Icons.ios_share_rounded, size: 16),
                  label: const Text('Экспорт JSON'),
                ),
                OutlinedButton.icon(
                  onPressed: _importJson,
                  icon: const Icon(Icons.file_download_outlined, size: 16),
                  label: const Text('Импорт JSON'),
                ),
              ],
            ),
          ],
        ),
        1 => ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 18),
          children: [
            Text(
              'Быстрые палитры',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final preset in AccentPreset.presets)
                  ChoiceChip(
                    avatar: Container(
                      width: 14,
                      height: 14,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: LinearGradient(
                          colors: [preset.primary, preset.secondary],
                        ),
                      ),
                    ),
                    label: Text(preset.name),
                    selected: appearance.accentId == preset.id,
                    onSelected: (_) => notifier.selectAccentPreset(preset),
                  ),
              ],
            ),
            const Divider(height: 24),
            Text(
              'Цветовой круг (HSV)',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _colorChip('Акцент 1', tokens.accent, () {
                  _pickColorWheel(
                    title: 'Основной акцент',
                    initial: tokens.accent,
                    onPicked: (c) => notifier.setCustomColors(accent: c),
                  );
                }),
                _colorChip('Акцент 2', tokens.accentSecondary, () {
                  _pickColorWheel(
                    title: 'Второй цвет градиента',
                    initial: tokens.accentSecondary,
                    onPicked: (c) => notifier.setCustomColors(secondary: c),
                  );
                }),
                _colorChip('Фон окна', tokens.canvas, () {
                  _pickColorWheel(
                    title: 'Фон приложения',
                    initial: tokens.canvas,
                    onPicked: (c) => notifier.setCustomColors(canvas: c),
                  );
                }),
                _colorChip('Карточки', tokens.surface, () {
                  _pickColorWheel(
                    title: 'Фон карточек',
                    initial: tokens.surface,
                    onPicked: (c) => notifier.setCustomColors(surface: c),
                  );
                }),
                _colorChip('Панели', tokens.surfaceElevated, () {
                  _pickColorWheel(
                    title: 'Вторичные панели и мини-плеер',
                    initial: tokens.surfaceElevated,
                    onPicked: (c) => notifier.setCustomColors(elevated: c),
                  );
                }),
                _colorChip('Рамки', tokens.borderSubtle, () {
                  _pickColorWheel(
                    title: 'Цвет рамок',
                    initial: tokens.borderSubtle,
                    onPicked: (c) => notifier.setCustomColors(border: c),
                  );
                }),
                _colorChip('Текст', tokens.textPrimary, () {
                  _pickColorWheel(
                    title: 'Основной текст',
                    initial: tokens.textPrimary,
                    onPicked: (c) => notifier.setCustomColors(text: c),
                  );
                }),
                _colorChip('Подписи', tokens.textSecondary, () {
                  _pickColorWheel(
                    title: 'Подзаголовки и описания',
                    initial: tokens.textSecondary,
                    onPicked: (c) => notifier.setCustomColors(secondaryText: c),
                  );
                }),
              ],
            ),
            const Divider(height: 24),
            _sliderRow(
              label: 'Мягкое свечение (Glow)',
              valueLabel: '${(appearance.glowIntensity * 100).round()}%',
              value: appearance.glowIntensity,
              min: 0.0,
              max: 1.8,
              onChanged: notifier.setGlowIntensity,
            ),
            _sliderRow(
              label: 'Прозрачность панелей',
              valueLabel: '${(appearance.glassOpacity * 100).round()}%',
              value: appearance.glassOpacity,
              min: 0.45,
              max: 1.0,
              onChanged: notifier.setGlassOpacity,
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Фоновый градиент (Ambient Glow)'),
              value: appearance.ambientGradient,
              onChanged: notifier.setAmbientGradient,
            ),
          ],
        ),
        2 => ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 18),
          children: [
            Text(
              'Форма обложки',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final shape in CoverArtShape.values)
                  ChoiceChip(
                    label: Text(shape.label),
                    selected: appearance.coverShape == shape,
                    onSelected: (_) => notifier.setCoverShape(shape),
                  ),
              ],
            ),
            const SizedBox(height: 14),
            _sliderRow(
              label: 'Размер обложки в плеере',
              valueLabel: '${appearance.coverSize.round()} px',
              value: appearance.coverSize,
              min: 170,
              max: 248,
              onChanged: notifier.setCoverSize,
            ),
            _sliderRow(
              label: 'Высота нижнего мини-плеера',
              valueLabel: '${appearance.miniPlayerHeight.round()} px',
              value: appearance.miniPlayerHeight,
              min: 50,
              max: 76,
              onChanged: notifier.setMiniPlayerHeight,
            ),
            const Divider(height: 20),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Бейджи в углу плеера (Источник, BPM, Год)'),
              value: appearance.showPlayerBadges,
              onChanged: notifier.setShowPlayerBadges,
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Ультра-компактный мини-плеер (52 px)'),
              value: appearance.compactMiniPlayer,
              onChanged: notifier.setCompactMiniPlayer,
            ),
          ],
        ),
        3 => ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 18),
          children: [
            const InterfaceTuningControls(),
            const SizedBox(height: 14),
            Text(
              'Плотность списков',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            SegmentedButton<UiDensity>(
              showSelectedIcon: false,
              segments: [
                for (final d in UiDensity.values)
                  ButtonSegment(value: d, label: Text(d.label)),
              ],
              selected: {appearance.density},
              onSelectionChanged: (s) => notifier.setDensity(s.first),
            ),
            const SizedBox(height: 14),
            _sliderRow(
              label: 'Скругление карточек',
              valueLabel: '${appearance.cardRadius.round()} px',
              value: appearance.cardRadius,
              min: 0,
              max: 28,
              onChanged: notifier.setCardRadius,
            ),
            _sliderRow(
              label: 'Скругление кнопок',
              valueLabel: '${appearance.buttonRadius.round()} px',
              value: appearance.buttonRadius,
              min: 0,
              max: 24,
              onChanged: notifier.setButtonRadius,
            ),
            _sliderRow(
              label: 'Толщина рамок',
              valueLabel: '${appearance.borderWidth.toStringAsFixed(1)} px',
              value: appearance.borderWidth,
              min: 0.5,
              max: 2.5,
              divisions: 8,
              onChanged: notifier.setBorderWidth,
            ),
            _sliderRow(
              label: 'Видимость рамок',
              valueLabel: '${(appearance.borderOpacity * 100).round()}%',
              value: appearance.borderOpacity,
              min: 0.0,
              max: 1.0,
              onChanged: notifier.setBorderOpacity,
            ),
            _sliderRow(
              label: 'Ширина боковой панели (ПК)',
              valueLabel: '${appearance.sidebarWidth.round()} px',
              value: appearance.sidebarWidth,
              min: 148,
              max: 244,
              onChanged: notifier.setSidebarWidth,
            ),
          ],
        ),
        _ => ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 18),
          children: [
            Text(
              'Масштаб интерфейса',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            SegmentedButton<UiScalePreset>(
              showSelectedIcon: false,
              segments: [
                for (final p in UiScalePreset.values)
                  ButtonSegment(value: p, label: Text(p.label)),
              ],
              selected: {appearance.uiScale},
              onSelectionChanged: (s) => notifier.setUiScale(s.first),
            ),
            const SizedBox(height: 14),
            _sliderRow(
              label: 'Точный масштаб шрифтов и UI',
              valueLabel: '${(appearance.uiScaleFactor * 100).round()}%',
              value: appearance.uiScaleFactor,
              min: 0.80,
              max: 1.20,
              onChanged: notifier.setUiScaleFactor,
            ),
            _sliderRow(
              label: 'Скорость анимаций',
              valueLabel: appearance.animationScale < 0.1
                  ? 'Выкл'
                  : '${(appearance.animationScale * 100).round()}%',
              value: appearance.animationScale,
              min: 0.0,
              max: 1.6,
              onChanged: notifier.setAnimationScale,
            ),
            const Divider(height: 20),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Показывать #теги под треками в медиатеке'),
              value: appearance.showTrackTags,
              onChanged: notifier.setShowTrackTags,
            ),
          ],
        ),
      },
    );

    final livePreviewPane = _StudioLivePreview(
      tokens: tokens,
      appearance: appearance,
    );

    if (widget.isDialog) {
      return ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1100, maxHeight: 720),
        child: Material(
          color: tokens.canvas,
          elevation: 24,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(22),
            side: BorderSide(color: tokens.borderSubtle, width: 1.2),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              Container(
                padding: const EdgeInsets.fromLTRB(20, 12, 12, 12),
                decoration: BoxDecoration(
                  color: tokens.surface,
                  border: Border(
                    bottom: BorderSide(color: tokens.borderSubtle),
                  ),
                ),
                child: Row(
                  children: [
                    Icon(Icons.auto_fix_high_rounded, color: tokens.accent),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Редактор внешнего вида OpenDeck',
                            key: const Key('appearance-studio-title'),
                            style: Theme.of(context).textTheme.titleMedium
                                ?.copyWith(fontWeight: FontWeight.w800),
                          ),
                          Text(
                            _statusMessage ??
                                'Изменения применяются мгновенно в реальном времени',
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(
                                  color: _statusMessage != null
                                      ? tokens.accentSecondary
                                      : tokens.textSecondary,
                                ),
                          ),
                        ],
                      ),
                    ),
                    if (hasChanges) ...[
                      TextButton.icon(
                        key: const Key('appearance-studio-undo-btn'),
                        onPressed: () {
                          notifier.applySettings(_initialSnapshot);
                          setState(
                            () => _statusMessage = 'Изменения отменены.',
                          );
                        },
                        icon: const Icon(Icons.undo_rounded, size: 17),
                        label: const Text('Отменить'),
                      ),
                      const SizedBox(width: 4),
                    ],
                    TextButton.icon(
                      onPressed: () {
                        notifier.resetDefaults();
                        setState(
                          () => _statusMessage =
                              'Возвращён стиль по умолчанию (OpenDeck Неон).',
                        );
                      },
                      icon: const Icon(Icons.restart_alt_rounded, size: 17),
                      label: const Text('Сброс'),
                    ),
                    const SizedBox(width: 6),
                    FilledButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Text('Готово'),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Row(
                  children: [
                    Expanded(
                      flex: 6,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          tabsBar,
                          Expanded(child: activePage),
                        ],
                      ),
                    ),
                    VerticalDivider(width: 1, color: tokens.borderSubtle),
                    Expanded(
                      flex: 4,
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: livePreviewPane,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Редактор внешнего вида',
          key: Key('appearance-studio-title'),
        ),
        actions: [
          if (hasChanges)
            IconButton(
              tooltip: 'Отменить изменения',
              onPressed: () {
                notifier.applySettings(_initialSnapshot);
                setState(() => _statusMessage = 'Изменения отменены.');
              },
              icon: const Icon(Icons.undo_rounded),
            ),
          IconButton(
            tooltip: 'Сброс',
            onPressed: notifier.resetDefaults,
            icon: const Icon(Icons.restart_alt_rounded),
          ),
        ],
      ),
      body: Column(
        children: [
          SizedBox(
            height: 196,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 6, 12, 4),
              child: livePreviewPane,
            ),
          ),
          if (_statusMessage != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
              child: Text(
                _statusMessage!,
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(color: tokens.accentSecondary),
              ),
            ),
          tabsBar,
          Expanded(child: activePage),
        ],
      ),
    );
  }

  Widget _colorChip(String label, Color color, VoidCallback onTap) {
    return ActionChip(
      avatar: Container(
        width: 16,
        height: 16,
        decoration: BoxDecoration(
          color: color,
          shape: BoxShape.circle,
          border: Border.all(color: Colors.white38),
        ),
      ),
      label: Text('$label (${colorToHex(color)})'),
      onPressed: onTap,
    );
  }

  Widget _sliderRow({
    required String label,
    required String valueLabel,
    required double value,
    required double min,
    required double max,
    int? divisions,
    required ValueChanged<double> onChanged,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(child: Text(label)),
            Text(
              valueLabel,
              style: TextStyle(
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

class _StudioLivePreview extends StatelessWidget {
  const _StudioLivePreview({required this.tokens, required this.appearance});

  final DesignTokens tokens;
  final AppearanceSettings appearance;

  @override
  Widget build(BuildContext context) {
    final surfaceColor = switch (appearance.surfaceStyle) {
      AppSurfaceStyle.outline => Colors.transparent,
      AppSurfaceStyle.glass => tokens.surface.withValues(
        alpha: appearance.glassOpacity.clamp(0.55, 0.96),
      ),
      AppSurfaceStyle.solid => tokens.surface,
    };

    final borderColor = appearance.surfaceStyle == AppSurfaceStyle.outline
        ? tokens.accent.withValues(alpha: 0.45)
        : tokens.borderSubtle.withValues(alpha: tokens.borderOpacity);

    return Container(
      decoration: BoxDecoration(
        color: tokens.canvas,
        borderRadius: BorderRadius.circular(tokens.cardRadius),
        border: Border.all(
          color: tokens.borderSubtle.withValues(alpha: tokens.borderOpacity),
          width: appearance.borderWidth,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (appearance.ambientGradient &&
              appearance.backgroundStyle != AppBackgroundStyle.solid)
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: RadialGradient(
                  center: const Alignment(-0.4, -0.5),
                  radius: 1.15,
                  colors: [
                    tokens.accent.withValues(
                      alpha: (0.20 * tokens.glowIntensity).clamp(0.0, 0.34),
                    ),
                    tokens.accentSecondary.withValues(
                      alpha: (0.10 * tokens.glowIntensity).clamp(0.0, 0.18),
                    ),
                    Colors.transparent,
                  ],
                ),
              ),
            ),
          LayoutBuilder(
            builder: (context, constraints) {
              final compact = constraints.maxHeight < 230;
              final miniCover = compact ? 74.0 : 126.0;
              return Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  children: [
                    // Mini Top Bar
                    Row(
                      children: [
                        const OpenDeckLogo(size: 18),
                        const SizedBox(width: 6),
                        Text(
                          'Предпросмотр',
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(fontWeight: FontWeight.w700),
                        ),
                        const Spacer(),
                        if (appearance.showPlayerBadges)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: tokens.accent.withValues(alpha: 0.18),
                              borderRadius: BorderRadius.circular(
                                tokens.buttonRadius,
                              ),
                            ),
                            child: Text(
                              '128 BPM',
                              style: TextStyle(
                                fontSize: 9.5,
                                fontWeight: FontWeight.w700,
                                color: tokens.accent,
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Expanded(
                      child: Center(
                        child: Container(
                          width: double.infinity,
                          padding: EdgeInsets.all(compact ? 8 : 14),
                          decoration: BoxDecoration(
                            color: surfaceColor,
                            borderRadius: BorderRadius.circular(
                              tokens.cardRadius,
                            ),
                            border: Border.all(
                              color: borderColor,
                              width: appearance.borderWidth,
                            ),
                          ),
                          child: compact
                              ? Row(
                                  children: [
                                    _previewCover(miniCover),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        mainAxisAlignment:
                                            MainAxisAlignment.center,
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            'Midnight Synthwave',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontWeight: FontWeight.w700,
                                              fontSize: 13.5,
                                            ),
                                          ),
                                          Text(
                                            'OpenDeck Preview',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: Theme.of(
                                              context,
                                            ).textTheme.bodySmall,
                                          ),
                                          if (appearance.showTrackTags)
                                            Text(
                                              '#synthwave  #night',
                                              style: TextStyle(
                                                fontSize: 10.5,
                                                color: tokens.accent,
                                              ),
                                            ),
                                        ],
                                      ),
                                    ),
                                    _previewPlayCircle(34),
                                  ],
                                )
                              : SingleChildScrollView(
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      _previewCover(miniCover),
                                      const SizedBox(height: 12),
                                      Text(
                                        'Midnight Synthwave',
                                        style: Theme.of(context)
                                            .textTheme
                                            .titleMedium
                                            ?.copyWith(
                                              fontWeight: FontWeight.w700,
                                            ),
                                      ),
                                      Text(
                                        'OpenDeck Preview',
                                        style: Theme.of(
                                          context,
                                        ).textTheme.bodySmall,
                                      ),
                                      if (appearance.showTrackTags) ...[
                                        const SizedBox(height: 4),
                                        Text(
                                          '#synthwave  #night  #drive',
                                          style: TextStyle(
                                            fontSize: 11,
                                            color: tokens.accent,
                                          ),
                                        ),
                                      ],
                                      const SizedBox(height: 12),
                                      Row(
                                        mainAxisAlignment:
                                            MainAxisAlignment.center,
                                        children: [
                                          Icon(
                                            Icons.skip_previous_rounded,
                                            color: tokens.textPrimary,
                                          ),
                                          const SizedBox(width: 12),
                                          _previewPlayCircle(42),
                                          const SizedBox(width: 12),
                                          Icon(
                                            Icons.skip_next_rounded,
                                            color: tokens.textPrimary,
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                        ),
                      ),
                    ),
                    if (!compact) ...[
                      const SizedBox(height: 10),
                      // Mini-player preview reflecting MiniPlayerStyle
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 7,
                        ),
                        decoration: BoxDecoration(
                          color: tokens.surfaceElevated.withValues(alpha: 0.90),
                          borderRadius: BorderRadius.circular(
                            appearance.miniPlayerStyle ==
                                    MiniPlayerStyle.floating
                                ? (tokens.cardRadius * 0.85).clamp(10, 20)
                                : 4,
                          ),
                          border: Border.all(
                            color: tokens.borderSubtle.withValues(
                              alpha: tokens.borderOpacity,
                            ),
                          ),
                        ),
                        child: Row(
                          children: [
                            Container(
                              width: 24,
                              height: 24,
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(6),
                                gradient: LinearGradient(
                                  colors: [
                                    tokens.accent,
                                    tokens.accentSecondary,
                                  ],
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Container(
                                height: 4,
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(999),
                                  color: tokens.borderSubtle,
                                ),
                                child: FractionallySizedBox(
                                  alignment: Alignment.centerLeft,
                                  widthFactor: 0.56,
                                  child: DecoratedBox(
                                    decoration: BoxDecoration(
                                      borderRadius: BorderRadius.circular(999),
                                      color: tokens.accent,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              appearance.miniPlayerStyle.label,
                              style: TextStyle(
                                fontSize: 10,
                                color: tokens.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _previewCover(double size) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(
        switch (appearance.coverShape) {
          CoverArtShape.circle => 999,
          CoverArtShape.square => 6,
          CoverArtShape.rounded => 16,
        },
      ),
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          tokens.accent.withValues(alpha: 0.85),
          tokens.accentSecondary.withValues(alpha: 0.85),
        ],
      ),
    ),
    child: const Icon(Icons.music_note_rounded, size: 34, color: Colors.white),
  );

  Widget _previewPlayCircle(double size) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      color: tokens.accent,
      borderRadius: BorderRadius.circular(tokens.buttonRadius.clamp(8, 999)),
    ),
    child: Icon(
      Icons.pause_rounded,
      color: const Color(0xFF0E0F12),
      size: size * 0.54,
    ),
  );
}

class _StudioStyleCard extends StatelessWidget {
  const _StudioStyleCard({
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
    final s = style.settings;
    final bg = s.customCanvasColor ?? const Color(0xFF0E0F12);
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onApply,
        child: Container(
          width: 158,
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: isActive ? s.accentColor : Colors.white12,
              width: isActive ? 2 : 1,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 16,
                    height: 16,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: LinearGradient(
                        colors: [s.accentColor, s.secondaryColor],
                      ),
                    ),
                  ),
                  const Spacer(),
                  if (isActive)
                    Icon(
                      Icons.check_circle_rounded,
                      size: 16,
                      color: s.accentColor,
                    )
                  else if (onDelete != null)
                    GestureDetector(
                      onTap: onDelete,
                      child: const Icon(
                        Icons.delete_outline_rounded,
                        size: 16,
                        color: Colors.white54,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                style.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w700,
                  fontSize: 12.5,
                ),
              ),
              Text(
                '${s.backgroundStyle.label} • ${s.surfaceStyle.label}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white60, fontSize: 10.5),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StudioSaveStyleDialog extends StatefulWidget {
  const _StudioSaveStyleDialog();

  @override
  State<_StudioSaveStyleDialog> createState() => _StudioSaveStyleDialogState();
}

class _StudioSaveStyleDialogState extends State<_StudioSaveStyleDialog> {
  final TextEditingController _ctrl = TextEditingController();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Сохранить свой стиль'),
      content: TextField(
        controller: _ctrl,
        autofocus: true,
        decoration: const InputDecoration(
          labelText: 'Название стиля',
          hintText: 'Например: Неон Ночь',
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
          onPressed: () => Navigator.of(context).pop(_ctrl.text),
          child: const Text('Сохранить'),
        ),
      ],
    );
  }
}

class _StudioImportStyleDialog extends StatefulWidget {
  const _StudioImportStyleDialog();

  @override
  State<_StudioImportStyleDialog> createState() =>
      _StudioImportStyleDialogState();
}

class _StudioImportStyleDialogState extends State<_StudioImportStyleDialog> {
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
      content: TextField(
        controller: _ctrl,
        maxLines: 5,
        decoration: const InputDecoration(
          hintText: 'Вставьте JSON стиля или путь к .json файлу…',
          border: OutlineInputBorder(),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(null),
          child: const Text('Отмена'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_ctrl.text),
          child: const Text('Применить'),
        ),
      ],
    );
  }
}
