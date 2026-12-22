import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:opendeck_plugin_ui_theme_dark/ui_theme_dark.dart';
import 'package:path_provider/path_provider.dart';

export 'package:opendeck_plugin_ui_theme_dark/ui_theme_dark.dart';

/// Interface scale presets for desktop & mobile ergonomics.
enum UiScalePreset {
  compact('Компактный', 0.90),
  standard('Стандарт', 0.96),
  comfortable('Крупный', 1.04);

  const UiScalePreset(this.label, this.textScale);
  final String label;
  final double textScale;
}

extension DesignTokensBuildContext on BuildContext {
  DesignTokens get tokens =>
      Theme.of(this).extension<DesignTokens>() ?? DesignTokens.dark;
}

/// Curated accent color presets for live theme & FFT visualizer customization.
@immutable
class AccentPreset {
  const AccentPreset({
    required this.id,
    required this.name,
    required this.primary,
    required this.secondary,
  });

  final String id;
  final String name;
  final Color primary;
  final Color secondary;

  static const List<AccentPreset> presets = <AccentPreset>[
    AccentPreset(
      id: 'yandex_gold',
      name: 'Золото',
      primary: Color(0xFFFFD646),
      secondary: Color(0xFF1ED760),
    ),
    AccentPreset(
      id: 'spotify_emerald',
      name: 'Изумруд',
      primary: Color(0xFF1ED760),
      secondary: Color(0xFF2CE5C6),
    ),
    AccentPreset(
      id: 'neon_blue',
      name: 'Неон синий',
      primary: Color(0xFF4DA3FF),
      secondary: Color(0xFF7B61FF),
    ),
    AccentPreset(
      id: 'cyber_violet',
      name: 'Фиолет',
      primary: Color(0xFFB366FF),
      secondary: Color(0xFFFF5A9E),
    ),
    AccentPreset(
      id: 'coral_red',
      name: 'Коралл',
      primary: Color(0xFFFF5A6E),
      secondary: Color(0xFFFFB84D),
    ),
    AccentPreset(
      id: 'mint_teal',
      name: 'Бирюза',
      primary: Color(0xFF2CE5C6),
      secondary: Color(0xFF4DA3FF),
    ),
  ];
}

@immutable
class AppearanceSettings {
  const AppearanceSettings({
    this.mode = AppThemeMode.dark,
    this.accentId = 'yandex_gold',
    this.accentColor = const Color(0xFFFFD646),
    this.secondaryColor = const Color(0xFF1ED760),
    this.uiScale = UiScalePreset.compact,
    this.showFftVisualizer = true,
    this.compactMiniPlayer = false,
  });

  final AppThemeMode mode;
  final String accentId;
  final Color accentColor;
  final Color secondaryColor;
  final UiScalePreset uiScale;
  final bool showFftVisualizer;
  final bool compactMiniPlayer;

  AppearanceSettings copyWith({
    AppThemeMode? mode,
    String? accentId,
    Color? accentColor,
    Color? secondaryColor,
    UiScalePreset? uiScale,
    bool? showFftVisualizer,
    bool? compactMiniPlayer,
  }) {
    return AppearanceSettings(
      mode: mode ?? this.mode,
      accentId: accentId ?? this.accentId,
      accentColor: accentColor ?? this.accentColor,
      secondaryColor: secondaryColor ?? this.secondaryColor,
      uiScale: uiScale ?? this.uiScale,
      showFftVisualizer: showFftVisualizer ?? this.showFftVisualizer,
      compactMiniPlayer: compactMiniPlayer ?? this.compactMiniPlayer,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'mode': mode.name,
    'accentId': accentId,
    'uiScale': uiScale.name,
    'showFftVisualizer': showFftVisualizer,
    'compactMiniPlayer': compactMiniPlayer,
  };

  factory AppearanceSettings.fromJson(Map<String, dynamic> json) {
    final modeName = json['mode'] as String?;
    final mode = AppThemeMode.values.firstWhere(
      (m) => m.name == modeName,
      orElse: () => AppThemeMode.dark,
    );
    final accentId = json['accentId'] as String? ?? 'yandex_gold';
    final preset = AccentPreset.presets.firstWhere(
      (p) => p.id == accentId,
      orElse: () => AccentPreset.presets.first,
    );
    final scaleName = json['uiScale'] as String?;
    final scale = UiScalePreset.values.firstWhere(
      (s) => s.name == scaleName,
      orElse: () => UiScalePreset.compact,
    );
    return AppearanceSettings(
      mode: mode,
      accentId: preset.id,
      accentColor: preset.primary,
      secondaryColor: preset.secondary,
      uiScale: scale,
      showFftVisualizer: json['showFftVisualizer'] as bool? ?? true,
      compactMiniPlayer: json['compactMiniPlayer'] as bool? ?? false,
    );
  }
}

class AppearanceNotifier extends Notifier<AppearanceSettings> {
  static const _fileName = 'opendeck_appearance.json';
  bool _hydrated = false;

  @override
  AppearanceSettings build() {
    if (!_hydrated) {
      _hydrated = true;
      unawaited(_hydrateFromDisk());
    }
    return const AppearanceSettings();
  }

  Future<File?> _resolveFile() async {
    try {
      final dir = await getApplicationSupportDirectory();
      return File('${dir.path}${Platform.pathSeparator}$_fileName');
    } catch (_) {
      return null;
    }
  }

  Future<void> _hydrateFromDisk() async {
    try {
      final file = await _resolveFile();
      if (file == null || !file.existsSync()) return;
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is Map<String, dynamic>) {
        state = AppearanceSettings.fromJson(decoded);
      }
    } catch (_) {
      // Ignore corrupt/headless persistence errors.
    }
  }

  void _update(AppearanceSettings next) {
    state = next;
    unawaited(_saveToDisk(next));
  }

  Future<void> _saveToDisk(AppearanceSettings value) async {
    try {
      final file = await _resolveFile();
      if (file == null) return;
      await file.writeAsString(jsonEncode(value.toJson()));
    } catch (_) {}
  }

  void setMode(AppThemeMode mode) => _update(state.copyWith(mode: mode));

  void selectAccentPreset(AccentPreset preset) {
    _update(
      state.copyWith(
        accentId: preset.id,
        accentColor: preset.primary,
        secondaryColor: preset.secondary,
      ),
    );
  }

  void setUiScale(UiScalePreset scale) =>
      _update(state.copyWith(uiScale: scale));

  void setShowFftVisualizer(bool show) =>
      _update(state.copyWith(showFftVisualizer: show));

  void setCompactMiniPlayer(bool compact) =>
      _update(state.copyWith(compactMiniPlayer: compact));

  void resetDefaults() => _update(const AppearanceSettings());
}

final appearanceProvider =
    NotifierProvider<AppearanceNotifier, AppearanceSettings>(
      AppearanceNotifier.new,
    );

/// Backward-compatible theme mode provider synced with [appearanceProvider].
class ThemeModeNotifier extends Notifier<AppThemeMode> {
  @override
  AppThemeMode build() => ref.watch(appearanceProvider.select((s) => s.mode));

  void setMode(AppThemeMode mode) {
    ref.read(appearanceProvider.notifier).setMode(mode);
  }
}

final themeModeProvider = NotifierProvider<ThemeModeNotifier, AppThemeMode>(
  ThemeModeNotifier.new,
);

class AppTheme {
  const AppTheme._();

  static const _fallbackService = DarkUiThemeService();

  static ThemeData build(
    AppThemeMode mode, {
    UiThemeService? pluginService,
    AppearanceSettings? appearance,
  }) {
    final baseService = pluginService ?? _fallbackService;
    if (appearance == null) {
      return baseService.buildTheme(mode);
    }

    final baseTokens = baseService.tokensFor(mode).copyWith(
      accent: appearance.accentColor,
      accentSecondary: appearance.secondaryColor,
      miniPlayerHeight: appearance.compactMiniPlayer ? 52 : 60,
    );

    final customService = DarkUiThemeService(
      darkTokens: mode == AppThemeMode.dark ? baseTokens : DesignTokens.dark,
      amoledTokens: mode == AppThemeMode.amoled ? baseTokens : DesignTokens.amoled,
    );
    return customService.buildTheme(mode);
  }
}
