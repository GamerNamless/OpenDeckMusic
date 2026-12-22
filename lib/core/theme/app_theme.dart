import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:opendeck_plugin_ui_theme_dark/ui_theme_dark.dart';

export 'package:opendeck_plugin_ui_theme_dark/ui_theme_dark.dart';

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
    this.showFftVisualizer = true,
    this.compactMiniPlayer = false,
  });

  final AppThemeMode mode;
  final String accentId;
  final Color accentColor;
  final Color secondaryColor;
  final bool showFftVisualizer;
  final bool compactMiniPlayer;

  AppearanceSettings copyWith({
    AppThemeMode? mode,
    String? accentId,
    Color? accentColor,
    Color? secondaryColor,
    bool? showFftVisualizer,
    bool? compactMiniPlayer,
  }) {
    return AppearanceSettings(
      mode: mode ?? this.mode,
      accentId: accentId ?? this.accentId,
      accentColor: accentColor ?? this.accentColor,
      secondaryColor: secondaryColor ?? this.secondaryColor,
      showFftVisualizer: showFftVisualizer ?? this.showFftVisualizer,
      compactMiniPlayer: compactMiniPlayer ?? this.compactMiniPlayer,
    );
  }
}

class AppearanceNotifier extends Notifier<AppearanceSettings> {
  @override
  AppearanceSettings build() => const AppearanceSettings();

  void setMode(AppThemeMode mode) => state = state.copyWith(mode: mode);

  void selectAccentPreset(AccentPreset preset) {
    state = state.copyWith(
      accentId: preset.id,
      accentColor: preset.primary,
      secondaryColor: preset.secondary,
    );
  }

  void setShowFftVisualizer(bool show) =>
      state = state.copyWith(showFftVisualizer: show);

  void setCompactMiniPlayer(bool compact) =>
      state = state.copyWith(compactMiniPlayer: compact);

  void resetDefaults() => state = const AppearanceSettings();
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
      miniPlayerHeight: appearance.compactMiniPlayer ? 60 : 72,
    );

    final customService = DarkUiThemeService(
      darkTokens: mode == AppThemeMode.dark ? baseTokens : DesignTokens.dark,
      amoledTokens: mode == AppThemeMode.amoled ? baseTokens : DesignTokens.amoled,
    );
    return customService.buildTheme(mode);
  }
}
