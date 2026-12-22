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

String colorToHex(Color c) {
  final r = (c.r * 255).round().clamp(0, 255).toRadixString(16).padLeft(2, '0');
  final g = (c.g * 255).round().clamp(0, 255).toRadixString(16).padLeft(2, '0');
  final b = (c.b * 255).round().clamp(0, 255).toRadixString(16).padLeft(2, '0');
  return '#${(r + g + b).toUpperCase()}';
}

Color? tryParseHexColor(String? raw) {
  if (raw == null) return null;
  var cleaned = raw.trim().replaceFirst('#', '');
  if (cleaned.length == 6) cleaned = 'FF$cleaned';
  if (cleaned.length != 8) return null;
  final value = int.tryParse(cleaned, radix: 16);
  return value != null ? Color(value) : null;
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
    this.customCanvasColor,
    this.customSurfaceColor,
    this.customBorderColor,
    this.customTextColor,
    this.uiScale = UiScalePreset.compact,
    this.uiScaleFactor = 0.90,
    this.cardRadius = 13.0,
    this.buttonRadius = 11.0,
    this.sidebarWidth = 180.0,
    this.glowIntensity = 1.0,
    this.animationScale = 1.0,
    this.showFftVisualizer = true,
    this.fftStyle = FftVisualizerStyle.bars,
    this.fftBarCount = 32,
    this.compactMiniPlayer = false,
  });

  final AppThemeMode mode;
  final String accentId;
  final Color accentColor;
  final Color secondaryColor;
  final Color? customCanvasColor;
  final Color? customSurfaceColor;
  final Color? customBorderColor;
  final Color? customTextColor;
  final UiScalePreset uiScale;
  final double uiScaleFactor;
  final double cardRadius;
  final double buttonRadius;
  final double sidebarWidth;
  final double glowIntensity;
  final double animationScale;
  final bool showFftVisualizer;
  final FftVisualizerStyle fftStyle;
  final int fftBarCount;
  final bool compactMiniPlayer;

  AppearanceSettings copyWith({
    AppThemeMode? mode,
    String? accentId,
    Color? accentColor,
    Color? secondaryColor,
    Color? customCanvasColor,
    bool clearCustomCanvas = false,
    Color? customSurfaceColor,
    bool clearCustomSurface = false,
    Color? customBorderColor,
    bool clearCustomBorder = false,
    Color? customTextColor,
    bool clearCustomText = false,
    UiScalePreset? uiScale,
    double? uiScaleFactor,
    double? cardRadius,
    double? buttonRadius,
    double? sidebarWidth,
    double? glowIntensity,
    double? animationScale,
    bool? showFftVisualizer,
    FftVisualizerStyle? fftStyle,
    int? fftBarCount,
    bool? compactMiniPlayer,
  }) {
    return AppearanceSettings(
      mode: mode ?? this.mode,
      accentId: accentId ?? this.accentId,
      accentColor: accentColor ?? this.accentColor,
      secondaryColor: secondaryColor ?? this.secondaryColor,
      customCanvasColor: clearCustomCanvas
          ? null
          : (customCanvasColor ?? this.customCanvasColor),
      customSurfaceColor: clearCustomSurface
          ? null
          : (customSurfaceColor ?? this.customSurfaceColor),
      customBorderColor: clearCustomBorder
          ? null
          : (customBorderColor ?? this.customBorderColor),
      customTextColor: clearCustomText
          ? null
          : (customTextColor ?? this.customTextColor),
      uiScale: uiScale ?? this.uiScale,
      uiScaleFactor: uiScaleFactor ?? this.uiScaleFactor,
      cardRadius: cardRadius ?? this.cardRadius,
      buttonRadius: buttonRadius ?? this.buttonRadius,
      sidebarWidth: sidebarWidth ?? this.sidebarWidth,
      glowIntensity: glowIntensity ?? this.glowIntensity,
      animationScale: animationScale ?? this.animationScale,
      showFftVisualizer: showFftVisualizer ?? this.showFftVisualizer,
      fftStyle: fftStyle ?? this.fftStyle,
      fftBarCount: fftBarCount ?? this.fftBarCount,
      compactMiniPlayer: compactMiniPlayer ?? this.compactMiniPlayer,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'format': 'opendeck_style_v1',
    'mode': mode.name,
    'accentId': accentId,
    'accentColor': colorToHex(accentColor),
    'secondaryColor': colorToHex(secondaryColor),
    if (customCanvasColor != null)
      'customCanvasColor': colorToHex(customCanvasColor!),
    if (customSurfaceColor != null)
      'customSurfaceColor': colorToHex(customSurfaceColor!),
    if (customBorderColor != null)
      'customBorderColor': colorToHex(customBorderColor!),
    if (customTextColor != null)
      'customTextColor': colorToHex(customTextColor!),
    'uiScale': uiScale.name,
    'uiScaleFactor': uiScaleFactor,
    'cardRadius': cardRadius,
    'buttonRadius': buttonRadius,
    'sidebarWidth': sidebarWidth,
    'glowIntensity': glowIntensity,
    'animationScale': animationScale,
    'showFftVisualizer': showFftVisualizer,
    'fftStyle': fftStyle.name,
    'fftBarCount': fftBarCount,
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
    final fftName = json['fftStyle'] as String?;
    final fftStyle = FftVisualizerStyle.values.firstWhere(
      (s) => s.name == fftName,
      orElse: () => FftVisualizerStyle.bars,
    );
    final rawFactor = (json['uiScaleFactor'] as num?)?.toDouble();

    return AppearanceSettings(
      mode: mode,
      accentId: accentId,
      accentColor:
          tryParseHexColor(json['accentColor'] as String?) ?? preset.primary,
      secondaryColor:
          tryParseHexColor(json['secondaryColor'] as String?) ??
          preset.secondary,
      customCanvasColor: tryParseHexColor(json['customCanvasColor'] as String?),
      customSurfaceColor: tryParseHexColor(
        json['customSurfaceColor'] as String?,
      ),
      customBorderColor: tryParseHexColor(json['customBorderColor'] as String?),
      customTextColor: tryParseHexColor(json['customTextColor'] as String?),
      uiScale: scale,
      uiScaleFactor: (rawFactor ?? scale.textScale).clamp(0.80, 1.18),
      cardRadius:
          ((json['cardRadius'] as num?)?.toDouble() ?? 13.0).clamp(4.0, 24.0),
      buttonRadius:
          ((json['buttonRadius'] as num?)?.toDouble() ?? 11.0).clamp(4.0, 24.0),
      sidebarWidth: ((json['sidebarWidth'] as num?)?.toDouble() ?? 180.0)
          .clamp(148.0, 236.0),
      glowIntensity: ((json['glowIntensity'] as num?)?.toDouble() ?? 1.0)
          .clamp(0.0, 1.6),
      animationScale: ((json['animationScale'] as num?)?.toDouble() ?? 1.0)
          .clamp(0.0, 1.6),
      showFftVisualizer: json['showFftVisualizer'] as bool? ?? true,
      fftStyle: fftStyle,
      fftBarCount: ((json['fftBarCount'] as num?)?.toInt() ?? 32).clamp(16, 48),
      compactMiniPlayer: json['compactMiniPlayer'] as bool? ?? false,
    );
  }
}

/// Named UI style preset that users can save, load, delete, export, and import.
@immutable
class SavedUiStyle {
  const SavedUiStyle({
    required this.id,
    required this.name,
    required this.settings,
    this.isBuiltIn = false,
  });

  final String id;
  final String name;
  final AppearanceSettings settings;
  final bool isBuiltIn;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'name': name,
    'settings': settings.toJson(),
  };

  factory SavedUiStyle.fromJson(Map<String, dynamic> json) {
    final rawSettings = json['settings'];
    return SavedUiStyle(
      id: (json['id'] as String?) ??
          'style_${DateTime.now().microsecondsSinceEpoch}',
      name: (json['name'] as String?) ?? 'Пользовательский стиль',
      settings: rawSettings is Map<String, dynamic>
          ? AppearanceSettings.fromJson(rawSettings)
          : const AppearanceSettings(),
    );
  }

  static const List<SavedUiStyle> builtIns = <SavedUiStyle>[
    SavedUiStyle(
      id: 'builtin_opendeck_neon',
      name: 'OpenDeck Неон',
      isBuiltIn: true,
      settings: AppearanceSettings(
        mode: AppThemeMode.dark,
        accentId: 'custom',
        accentColor: Color(0xFF8B5CF6),
        secondaryColor: Color(0xFF06B6D4),
        customCanvasColor: Color(0xFF0C0E16),
        customSurfaceColor: Color(0xFF141826),
        customBorderColor: Color(0xFF262D42),
        cardRadius: 14,
        buttonRadius: 12,
        fftStyle: FftVisualizerStyle.mirror,
      ),
    ),
    SavedUiStyle(
      id: 'builtin_yandex_gold',
      name: 'Яндекс Золото',
      isBuiltIn: true,
      settings: AppearanceSettings(
        mode: AppThemeMode.dark,
        accentId: 'yandex_gold',
        accentColor: Color(0xFFFFD646),
        secondaryColor: Color(0xFF1ED760),
      ),
    ),
    SavedUiStyle(
      id: 'builtin_spotify_amoled',
      name: 'Spotify AMOLED',
      isBuiltIn: true,
      settings: AppearanceSettings(
        mode: AppThemeMode.amoled,
        accentId: 'spotify_emerald',
        accentColor: Color(0xFF1ED760),
        secondaryColor: Color(0xFF2CE5C6),
        cardRadius: 12,
      ),
    ),
    SavedUiStyle(
      id: 'builtin_cyber_pink',
      name: 'Киберпанк Розовый',
      isBuiltIn: true,
      settings: AppearanceSettings(
        mode: AppThemeMode.amoled,
        accentId: 'custom',
        accentColor: Color(0xFFF472B6),
        secondaryColor: Color(0xFF38BDF8),
        customCanvasColor: Color(0xFF090712),
        customSurfaceColor: Color(0xFF141024),
        customBorderColor: Color(0xFF31244D),
        cardRadius: 8,
        buttonRadius: 8,
        glowIntensity: 1.4,
        fftStyle: FftVisualizerStyle.dots,
      ),
    ),
    SavedUiStyle(
      id: 'builtin_nord_minimal',
      name: 'Северный Минимал',
      isBuiltIn: true,
      settings: AppearanceSettings(
        mode: AppThemeMode.dark,
        accentId: 'custom',
        accentColor: Color(0xFF88C0D0),
        secondaryColor: Color(0xFFA3BE8C),
        customCanvasColor: Color(0xFF1B2028),
        customSurfaceColor: Color(0xFF232934),
        customBorderColor: Color(0xFF343D4D),
        cardRadius: 10,
        glowIntensity: 0.4,
      ),
    ),
  ];
}

class SavedStylesNotifier extends Notifier<List<SavedUiStyle>> {
  static const _fileName = 'opendeck_saved_styles.json';
  bool _hydrated = false;

  @override
  List<SavedUiStyle> build() {
    if (!_hydrated) {
      _hydrated = true;
      unawaited(_hydrate());
    }
    return SavedUiStyle.builtIns;
  }

  Future<File?> _resolveFile() async {
    try {
      final dir = await getApplicationSupportDirectory();
      return File('${dir.path}${Platform.pathSeparator}$_fileName');
    } catch (_) {
      return null;
    }
  }

  Future<void> _hydrate() async {
    try {
      final file = await _resolveFile();
      if (file == null || !file.existsSync()) return;
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is List && ref.mounted) {
        final custom = decoded
            .whereType<Map<String, dynamic>>()
            .map(SavedUiStyle.fromJson)
            .toList();
        state = <SavedUiStyle>[...SavedUiStyle.builtIns, ...custom];
      }
    } catch (_) {}
  }

  Future<void> _persistCustom(List<SavedUiStyle> all) async {
    try {
      final file = await _resolveFile();
      if (file == null) return;
      final custom = all.where((s) => !s.isBuiltIn).map((s) => s.toJson()).toList();
      await file.writeAsString(jsonEncode(custom));
    } catch (_) {}
  }

  void saveStyle(String name, AppearanceSettings settings) {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return;
    final entry = SavedUiStyle(
      id: 'user_${DateTime.now().microsecondsSinceEpoch}',
      name: trimmed,
      settings: settings,
    );
    final next = <SavedUiStyle>[...state, entry];
    state = next;
    unawaited(_persistCustom(next));
  }

  void deleteStyle(String id) {
    final next = state.where((s) => s.isBuiltIn || s.id != id).toList();
    state = next;
    unawaited(_persistCustom(next));
  }
}

final savedStylesProvider =
    NotifierProvider<SavedStylesNotifier, List<SavedUiStyle>>(
      SavedStylesNotifier.new,
    );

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
      if (decoded is Map<String, dynamic> && ref.mounted) {
        state = AppearanceSettings.fromJson(decoded);
      }
    } catch (_) {}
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

  void applySettings(AppearanceSettings settings) => _update(settings);

  void setMode(AppThemeMode mode) => _update(
    state.copyWith(
      mode: mode,
      clearCustomCanvas: true,
      clearCustomSurface: true,
      clearCustomBorder: true,
    ),
  );

  void selectAccentPreset(AccentPreset preset) {
    _update(
      state.copyWith(
        accentId: preset.id,
        accentColor: preset.primary,
        secondaryColor: preset.secondary,
      ),
    );
  }

  void setCustomColors({
    Color? accent,
    Color? secondary,
    Color? canvas,
    Color? surface,
    Color? border,
    Color? text,
  }) {
    _update(
      state.copyWith(
        accentId: accent != null || secondary != null ? 'custom' : null,
        accentColor: accent,
        secondaryColor: secondary,
        customCanvasColor: canvas,
        customSurfaceColor: surface,
        customBorderColor: border,
        customTextColor: text,
      ),
    );
  }

  void setUiScale(UiScalePreset scale) => _update(
    state.copyWith(uiScale: scale, uiScaleFactor: scale.textScale),
  );

  void setUiScaleFactor(double factor) =>
      _update(state.copyWith(uiScaleFactor: factor.clamp(0.80, 1.18)));

  void setCardRadius(double radius) =>
      _update(state.copyWith(cardRadius: radius.clamp(4.0, 24.0)));

  void setButtonRadius(double radius) =>
      _update(state.copyWith(buttonRadius: radius.clamp(4.0, 24.0)));

  void setSidebarWidth(double width) =>
      _update(state.copyWith(sidebarWidth: width.clamp(148.0, 236.0)));

  void setGlowIntensity(double intensity) =>
      _update(state.copyWith(glowIntensity: intensity.clamp(0.0, 1.6)));

  void setAnimationScale(double scale) =>
      _update(state.copyWith(animationScale: scale.clamp(0.0, 1.6)));

  void setShowFftVisualizer(bool show) =>
      _update(state.copyWith(showFftVisualizer: show));

  void setFftStyle(FftVisualizerStyle style) =>
      _update(state.copyWith(fftStyle: style));

  void setFftBarCount(int count) =>
      _update(state.copyWith(fftBarCount: count.clamp(16, 48)));

  void setCompactMiniPlayer(bool compact) =>
      _update(state.copyWith(compactMiniPlayer: compact));

  /// Imports a full style JSON string (either raw AppearanceSettings or SavedUiStyle wrapper).
  bool importStyleJson(String rawJson) {
    try {
      final decoded = jsonDecode(rawJson);
      if (decoded is! Map<String, dynamic>) return false;
      final map = decoded['settings'] is Map<String, dynamic>
          ? decoded['settings'] as Map<String, dynamic>
          : decoded;
      _update(AppearanceSettings.fromJson(map));
      return true;
    } catch (_) {
      return false;
    }
  }

  String exportStyleJson({String? styleName}) {
    final payload = <String, dynamic>{
      if (styleName != null && styleName.trim().isNotEmpty)
        'name': styleName.trim(),
      'settings': state.toJson(),
    };
    return const JsonEncoder.withIndent('  ').convert(payload);
  }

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

    final defaultTokens = baseService.tokensFor(mode);
    final surface = appearance.customSurfaceColor ?? defaultTokens.surface;
    final elevated = appearance.customSurfaceColor != null
        ? Color.lerp(surface, Colors.white, 0.06)!
        : defaultTokens.surfaceElevated;
    final textPrimary =
        appearance.customTextColor ?? defaultTokens.textPrimary;
    final textSecondary = appearance.customTextColor != null
        ? textPrimary.withValues(alpha: 0.65)
        : defaultTokens.textSecondary;

    final baseTokens = defaultTokens.copyWith(
      canvas: appearance.customCanvasColor ?? defaultTokens.canvas,
      surface: surface,
      surfaceElevated: elevated,
      surfaceGlass: surface.withValues(alpha: 0.85),
      borderSubtle: appearance.customBorderColor ?? defaultTokens.borderSubtle,
      textPrimary: textPrimary,
      textSecondary: textSecondary,
      accent: appearance.accentColor,
      accentSecondary: appearance.secondaryColor,
      miniPlayerHeight: appearance.compactMiniPlayer ? 52 : 60,
      cardRadius: appearance.cardRadius,
      buttonRadius: appearance.buttonRadius,
      sidebarWidth: appearance.sidebarWidth,
      glowIntensity: appearance.glowIntensity,
      animationScale: appearance.animationScale,
      fftStyle: appearance.fftStyle,
      fftBarCount: appearance.fftBarCount,
    );

    final customService = DarkUiThemeService(
      darkTokens: mode == AppThemeMode.dark ? baseTokens : DesignTokens.dark,
      amoledTokens:
          mode == AppThemeMode.amoled ? baseTokens : DesignTokens.amoled,
    );
    return customService.buildTheme(mode);
  }
}
