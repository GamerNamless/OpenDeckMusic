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
    AccentPreset(
      id: 'lavender',
      name: 'Лаванда',
      primary: Color(0xFFB79CFF),
      secondary: Color(0xFFFF8FB8),
    ),
    AccentPreset(
      id: 'ocean',
      name: 'Океан',
      primary: Color(0xFF38BDF8),
      secondary: Color(0xFF22D3EE),
    ),
    AccentPreset(
      id: 'sunset',
      name: 'Закат',
      primary: Color(0xFFFF8A5B),
      secondary: Color(0xFFFF5E9C),
    ),
    AccentPreset(
      id: 'apple_samsung',
      name: 'Apple & Samsung',
      primary: Color(0xFFFA2D48),
      secondary: Color(0xFF38BDF8),
    ),
    AccentPreset(
      id: 'mono',
      name: 'Монохром',
      primary: Color(0xFFE5E7EB),
      secondary: Color(0xFF9CA3AF),
    ),
  ];
}

@immutable
class AppearanceSettings {
  const AppearanceSettings({
    this.mode = AppThemeMode.dark,
    this.accentId = 'custom',
    this.accentColor = const Color(0xFF8B5CF6),
    this.secondaryColor = const Color(0xFF06B6D4),
    this.customCanvasColor = const Color(0xFF080A12),
    this.customSurfaceColor = const Color(0xFF121625),
    this.customElevatedColor,
    this.customBorderColor = const Color(0xFF2E3556),
    this.customTextColor,
    this.customSecondaryTextColor,
    this.uiScale = UiScalePreset.compact,
    this.uiScaleFactor = 0.90,
    this.cardRadius = 20.0,
    this.buttonRadius = 14.0,
    this.borderWidth = 1.0,
    this.sidebarWidth = 194.0,
    this.glowIntensity = 1.15,
    this.borderOpacity = 0.78,
    this.animationScale = 1.0,
    this.showFftVisualizer = false,
    this.fftStyle = FftVisualizerStyle.auraRing,
    this.fftBarCount = 36,
    this.fftSensitivity = 1.25,
    this.coverShape = CoverArtShape.rounded,
    this.coverSize = 222.0,
    this.coverBounce = false,
    this.showPlayerBadges = true,
    this.showTrackTags = true,
    this.glassOpacity = 0.78,
    this.ambientGradient = true,
    this.density = UiDensity.compact,
    this.compactMiniPlayer = false,
    this.miniPlayerHeight = 62.0,
    this.backgroundStyle = AppBackgroundStyle.mesh,
    this.surfaceStyle = AppSurfaceStyle.glass,
    this.miniPlayerStyle = MiniPlayerStyle.floating,
    this.playerLayoutStyle = PlayerLayoutStyle.auto,
  });

  static const String storageFormat = 'opendeck_style_v5';

  final AppThemeMode mode;
  final String accentId;
  final Color accentColor;
  final Color secondaryColor;
  final Color? customCanvasColor;
  final Color? customSurfaceColor;
  final Color? customElevatedColor;
  final Color? customBorderColor;
  final Color? customTextColor;
  final Color? customSecondaryTextColor;
  final UiScalePreset uiScale;
  final double uiScaleFactor;
  final double cardRadius;
  final double buttonRadius;
  final double borderWidth;
  final double sidebarWidth;
  final double glowIntensity;
  final double borderOpacity;
  final double animationScale;
  final bool showFftVisualizer;
  final FftVisualizerStyle fftStyle;
  final int fftBarCount;
  final double fftSensitivity;
  final CoverArtShape coverShape;
  final double coverSize;
  final bool coverBounce;
  final bool showPlayerBadges;
  final bool showTrackTags;
  final double glassOpacity;
  final bool ambientGradient;
  final UiDensity density;
  final bool compactMiniPlayer;
  final double miniPlayerHeight;
  final AppBackgroundStyle backgroundStyle;
  final AppSurfaceStyle surfaceStyle;
  final MiniPlayerStyle miniPlayerStyle;
  final PlayerLayoutStyle playerLayoutStyle;

  AppearanceSettings copyWith({
    AppThemeMode? mode,
    String? accentId,
    Color? accentColor,
    Color? secondaryColor,
    Color? customCanvasColor,
    bool clearCustomCanvas = false,
    Color? customSurfaceColor,
    bool clearCustomSurface = false,
    Color? customElevatedColor,
    bool clearCustomElevated = false,
    Color? customBorderColor,
    bool clearCustomBorder = false,
    Color? customTextColor,
    bool clearCustomText = false,
    Color? customSecondaryTextColor,
    bool clearCustomSecondaryText = false,
    UiScalePreset? uiScale,
    double? uiScaleFactor,
    double? cardRadius,
    double? buttonRadius,
    double? borderWidth,
    double? sidebarWidth,
    double? glowIntensity,
    double? borderOpacity,
    double? animationScale,
    bool? showFftVisualizer,
    FftVisualizerStyle? fftStyle,
    int? fftBarCount,
    double? fftSensitivity,
    CoverArtShape? coverShape,
    double? coverSize,
    bool? coverBounce,
    bool? showPlayerBadges,
    bool? showTrackTags,
    double? glassOpacity,
    bool? ambientGradient,
    UiDensity? density,
    bool? compactMiniPlayer,
    double? miniPlayerHeight,
    AppBackgroundStyle? backgroundStyle,
    AppSurfaceStyle? surfaceStyle,
    MiniPlayerStyle? miniPlayerStyle,
    PlayerLayoutStyle? playerLayoutStyle,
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
      customElevatedColor: clearCustomElevated
          ? null
          : (customElevatedColor ?? this.customElevatedColor),
      customBorderColor: clearCustomBorder
          ? null
          : (customBorderColor ?? this.customBorderColor),
      customTextColor: clearCustomText
          ? null
          : (customTextColor ?? this.customTextColor),
      customSecondaryTextColor: clearCustomSecondaryText
          ? null
          : (customSecondaryTextColor ?? this.customSecondaryTextColor),
      uiScale: uiScale ?? this.uiScale,
      uiScaleFactor: uiScaleFactor ?? this.uiScaleFactor,
      cardRadius: cardRadius ?? this.cardRadius,
      buttonRadius: buttonRadius ?? this.buttonRadius,
      borderWidth: borderWidth ?? this.borderWidth,
      sidebarWidth: sidebarWidth ?? this.sidebarWidth,
      glowIntensity: glowIntensity ?? this.glowIntensity,
      borderOpacity: borderOpacity ?? this.borderOpacity,
      animationScale: animationScale ?? this.animationScale,
      showFftVisualizer: showFftVisualizer ?? this.showFftVisualizer,
      fftStyle: fftStyle ?? this.fftStyle,
      fftBarCount: fftBarCount ?? this.fftBarCount,
      fftSensitivity: fftSensitivity ?? this.fftSensitivity,
      coverShape: coverShape ?? this.coverShape,
      coverSize: coverSize ?? this.coverSize,
      coverBounce: coverBounce ?? this.coverBounce,
      showPlayerBadges: showPlayerBadges ?? this.showPlayerBadges,
      showTrackTags: showTrackTags ?? this.showTrackTags,
      glassOpacity: glassOpacity ?? this.glassOpacity,
      ambientGradient: ambientGradient ?? this.ambientGradient,
      density: density ?? this.density,
      compactMiniPlayer: compactMiniPlayer ?? this.compactMiniPlayer,
      miniPlayerHeight: miniPlayerHeight ?? this.miniPlayerHeight,
      backgroundStyle: backgroundStyle ?? this.backgroundStyle,
      surfaceStyle: surfaceStyle ?? this.surfaceStyle,
      miniPlayerStyle: miniPlayerStyle ?? this.miniPlayerStyle,
      playerLayoutStyle: playerLayoutStyle ?? this.playerLayoutStyle,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'format': storageFormat,
    'mode': mode.name,
    'accentId': accentId,
    'accentColor': colorToHex(accentColor),
    'secondaryColor': colorToHex(secondaryColor),
    if (customCanvasColor != null)
      'customCanvasColor': colorToHex(customCanvasColor!),
    if (customSurfaceColor != null)
      'customSurfaceColor': colorToHex(customSurfaceColor!),
    if (customElevatedColor != null)
      'customElevatedColor': colorToHex(customElevatedColor!),
    if (customBorderColor != null)
      'customBorderColor': colorToHex(customBorderColor!),
    if (customTextColor != null)
      'customTextColor': colorToHex(customTextColor!),
    if (customSecondaryTextColor != null)
      'customSecondaryTextColor': colorToHex(customSecondaryTextColor!),
    'uiScale': uiScale.name,
    'uiScaleFactor': uiScaleFactor,
    'cardRadius': cardRadius,
    'buttonRadius': buttonRadius,
    'borderWidth': borderWidth,
    'sidebarWidth': sidebarWidth,
    'glowIntensity': glowIntensity,
    'borderOpacity': borderOpacity,
    'animationScale': animationScale,
    'showFftVisualizer': showFftVisualizer,
    'fftStyle': fftStyle.name,
    'fftBarCount': fftBarCount,
    'fftSensitivity': fftSensitivity,
    'coverShape': coverShape.name,
    'coverSize': coverSize,
    'coverBounce': coverBounce,
    'showPlayerBadges': showPlayerBadges,
    'showTrackTags': showTrackTags,
    'glassOpacity': glassOpacity,
    'ambientGradient': ambientGradient,
    'density': density.name,
    'compactMiniPlayer': compactMiniPlayer,
    'miniPlayerHeight': miniPlayerHeight,
    'backgroundStyle': backgroundStyle.name,
    'surfaceStyle': surfaceStyle.name,
    'miniPlayerStyle': miniPlayerStyle.name,
    'playerLayoutStyle': playerLayoutStyle.name,
  };

  factory AppearanceSettings.fromJson(Map<String, dynamic> json) {
    final accentId = json['accentId'] as String? ?? 'custom';
    final preset = AccentPreset.presets.firstWhere(
      (p) => p.id == accentId,
      orElse: () => const AccentPreset(
        id: 'custom',
        name: 'OpenDeck Неон',
        primary: Color(0xFF8B5CF6),
        secondary: Color(0xFF06B6D4),
      ),
    );
    final scaleName = json['uiScale'] as String?;
    final scale = UiScalePreset.values.firstWhere(
      (s) => s.name == scaleName,
      orElse: () => UiScalePreset.compact,
    );
    final coverName = json['coverShape'] as String?;
    final coverShape = CoverArtShape.values.firstWhere(
      (c) => c.name == coverName,
      orElse: () => CoverArtShape.rounded,
    );
    final densityName = json['density'] as String?;
    final density = UiDensity.values.firstWhere(
      (d) => d.name == densityName,
      orElse: () => UiDensity.compact,
    );
    final rawFactor = (json['uiScaleFactor'] as num?)?.toDouble();
    final backgroundStyle = AppBackgroundStyle.values.firstWhere(
      (style) => style.name == json['backgroundStyle'],
      orElse: () => AppBackgroundStyle.mesh,
    );
    final surfaceStyle = AppSurfaceStyle.values.firstWhere(
      (style) => style.name == json['surfaceStyle'],
      orElse: () => AppSurfaceStyle.glass,
    );
    final miniPlayerStyle = MiniPlayerStyle.values.firstWhere(
      (style) => style.name == json['miniPlayerStyle'],
      orElse: () => MiniPlayerStyle.floating,
    );
    final playerLayoutStyle = PlayerLayoutStyle.values.firstWhere(
      (style) => style.name == json['playerLayoutStyle'],
      orElse: () => PlayerLayoutStyle.auto,
    );

    final modeName = json['mode'] as String?;
    final mode = AppThemeMode.values.firstWhere(
      (m) => m.name == modeName,
      orElse: () => AppThemeMode.dark,
    );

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
      customElevatedColor: tryParseHexColor(
        json['customElevatedColor'] as String?,
      ),
      customBorderColor: tryParseHexColor(json['customBorderColor'] as String?),
      customTextColor: tryParseHexColor(json['customTextColor'] as String?),
      customSecondaryTextColor: tryParseHexColor(
        json['customSecondaryTextColor'] as String?,
      ),
      uiScale: scale,
      uiScaleFactor: (rawFactor ?? scale.textScale).clamp(0.80, 1.20),
      cardRadius: ((json['cardRadius'] as num?)?.toDouble() ?? 18.0).clamp(
        0.0,
        28.0,
      ),
      buttonRadius: ((json['buttonRadius'] as num?)?.toDouble() ?? 13.0).clamp(
        0.0,
        24.0,
      ),
      borderWidth: ((json['borderWidth'] as num?)?.toDouble() ?? 1.0).clamp(
        0.5,
        2.5,
      ),
      sidebarWidth: ((json['sidebarWidth'] as num?)?.toDouble() ?? 186.0).clamp(
        148.0,
        244.0,
      ),
      glowIntensity: ((json['glowIntensity'] as num?)?.toDouble() ?? 0.85)
          .clamp(0.0, 1.8),
      borderOpacity: ((json['borderOpacity'] as num?)?.toDouble() ?? 0.85)
          .clamp(0.0, 1.0),
      animationScale: ((json['animationScale'] as num?)?.toDouble() ?? 1.0)
          .clamp(0.0, 1.6),
      showFftVisualizer: false,
      fftStyle: FftVisualizerStyle.bars,
      fftBarCount: ((json['fftBarCount'] as num?)?.toInt() ?? 36).clamp(16, 48),
      fftSensitivity: ((json['fftSensitivity'] as num?)?.toDouble() ?? 1.25)
          .clamp(0.5, 2.0),
      coverShape: coverShape,
      coverSize: ((json['coverSize'] as num?)?.toDouble() ?? 212.0).clamp(
        170.0,
        248.0,
      ),
      coverBounce: false,
      showPlayerBadges: json['showPlayerBadges'] as bool? ?? true,
      showTrackTags: json['showTrackTags'] as bool? ?? true,
      glassOpacity: ((json['glassOpacity'] as num?)?.toDouble() ?? 0.85).clamp(
        0.45,
        1.0,
      ),
      ambientGradient: json['ambientGradient'] as bool? ?? true,
      density: density,
      compactMiniPlayer: json['compactMiniPlayer'] as bool? ?? false,
      miniPlayerHeight: ((json['miniPlayerHeight'] as num?)?.toDouble() ?? 60.0)
          .clamp(50.0, 76.0),
      backgroundStyle: backgroundStyle,
      surfaceStyle: surfaceStyle,
      miniPlayerStyle: miniPlayerStyle,
      playerLayoutStyle: playerLayoutStyle,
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
      id:
          (json['id'] as String?) ??
          'style_${DateTime.now().microsecondsSinceEpoch}',
      name: (json['name'] as String?) ?? 'Пользовательский стиль',
      settings: rawSettings is Map<String, dynamic>
          ? AppearanceSettings.fromJson(rawSettings)
          : const AppearanceSettings(),
    );
  }

  static const List<SavedUiStyle> builtIns = <SavedUiStyle>[
    SavedUiStyle(
      id: 'builtin_apple_samsung',
      name: 'Apple & Samsung Glass',
      isBuiltIn: true,
      settings: AppearanceSettings(
        mode: AppThemeMode.dark,
        accentId: 'apple_samsung',
        accentColor: Color(0xFFFA2D48),
        secondaryColor: Color(0xFF38BDF8),
        customCanvasColor: Color(0xFF090A0F),
        customSurfaceColor: Color(0xFF141620),
        customBorderColor: Color(0xFF282D3F),
        cardRadius: 20,
        buttonRadius: 14,
        glassOpacity: 0.76,
        borderOpacity: 0.68,
        glowIntensity: 1.05,
        backgroundStyle: AppBackgroundStyle.mesh,
        surfaceStyle: AppSurfaceStyle.glass,
        miniPlayerStyle: MiniPlayerStyle.floating,
        playerLayoutStyle: PlayerLayoutStyle.split,
      ),
    ),
    SavedUiStyle(
      id: 'builtin_opendeck_neon',
      name: 'OpenDeck Неон',
      isBuiltIn: true,
      settings: AppearanceSettings(
        mode: AppThemeMode.dark,
        accentId: 'custom',
        accentColor: Color(0xFF8B5CF6),
        secondaryColor: Color(0xFF06B6D4),
        customCanvasColor: Color(0xFF080A12),
        customSurfaceColor: Color(0xFF121625),
        customBorderColor: Color(0xFF2E3556),
        cardRadius: 20,
        buttonRadius: 14,
        glowIntensity: 1.15,
        borderOpacity: 0.78,
        glassOpacity: 0.80,
        backgroundStyle: AppBackgroundStyle.mesh,
        surfaceStyle: AppSurfaceStyle.glass,
        fftStyle: FftVisualizerStyle.auraRing,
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
        backgroundStyle: AppBackgroundStyle.solid,
        surfaceStyle: AppSurfaceStyle.solid,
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
        backgroundStyle: AppBackgroundStyle.mesh,
        surfaceStyle: AppSurfaceStyle.outline,
        fftStyle: FftVisualizerStyle.auraRing,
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
        backgroundStyle: AppBackgroundStyle.solid,
        surfaceStyle: AppSurfaceStyle.solid,
      ),
    ),
    SavedUiStyle(
      id: 'builtin_ocean_glass',
      name: 'Океанское стекло',
      isBuiltIn: true,
      settings: AppearanceSettings(
        accentId: 'ocean',
        accentColor: Color(0xFF38BDF8),
        secondaryColor: Color(0xFF22D3EE),
        customCanvasColor: Color(0xFF07141D),
        customSurfaceColor: Color(0xFF0D2230),
        customBorderColor: Color(0xFF1D3B4D),
        cardRadius: 18,
        buttonRadius: 14,
        backgroundStyle: AppBackgroundStyle.mesh,
        surfaceStyle: AppSurfaceStyle.glass,
        playerLayoutStyle: PlayerLayoutStyle.split,
        glowIntensity: 1.15,
      ),
    ),
    SavedUiStyle(
      id: 'builtin_sunset_vinyl',
      name: 'Закатный винил',
      isBuiltIn: true,
      settings: AppearanceSettings(
        accentId: 'sunset',
        accentColor: Color(0xFFFF8A5B),
        secondaryColor: Color(0xFFFFC46B),
        customCanvasColor: Color(0xFF1B1014),
        customSurfaceColor: Color(0xFF28161F),
        customBorderColor: Color(0xFF462A36),
        cardRadius: 22,
        buttonRadius: 16,
        coverShape: CoverArtShape.circle,
        backgroundStyle: AppBackgroundStyle.aurora,
        surfaceStyle: AppSurfaceStyle.glass,
        playerLayoutStyle: PlayerLayoutStyle.split,
        glowIntensity: 1.25,
      ),
    ),
    SavedUiStyle(
      id: 'builtin_forest_calm',
      name: 'Лесной минимал',
      isBuiltIn: true,
      settings: AppearanceSettings(
        accentId: 'custom',
        accentColor: Color(0xFF9CCB8A),
        secondaryColor: Color(0xFFE3C77A),
        customCanvasColor: Color(0xFF0C1511),
        customSurfaceColor: Color(0xFF15211B),
        customBorderColor: Color(0xFF273A2F),
        cardRadius: 13,
        buttonRadius: 11,
        backgroundStyle: AppBackgroundStyle.aurora,
        surfaceStyle: AppSurfaceStyle.solid,
        glowIntensity: 0.45,
        playerLayoutStyle: PlayerLayoutStyle.compact,
      ),
    ),
  ];
}

class SavedStylesNotifier extends Notifier<List<SavedUiStyle>> {
  static const _fileName = 'opendeck_saved_styles.json';
  bool _hydrated = false;
  bool _userModified = false;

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
      if (decoded is List && ref.mounted && !_userModified) {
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
      final custom = all
          .where((s) => !s.isBuiltIn)
          .map((s) => s.toJson())
          .toList();
      await file.writeAsString(jsonEncode(custom));
    } catch (_) {}
  }

  void saveStyle(String name, AppearanceSettings settings) {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return;
    _userModified = true;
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
    _userModified = true;
    final next = state.where((s) => s.isBuiltIn || s.id != id).toList();
    state = next;
    unawaited(_persistCustom(next));
  }

  /// Merges imported custom styles without duplicating existing IDs or names.
  int mergeCustomStyles(List<SavedUiStyle> incoming) {
    final existingIds = state.map((s) => s.id).toSet();
    final existingNames = state.map((s) => s.name.trim().toLowerCase()).toSet();
    final toAdd = <SavedUiStyle>[];
    for (final s in incoming) {
      if (s.isBuiltIn) continue;
      if (existingIds.contains(s.id) ||
          existingNames.contains(s.name.trim().toLowerCase())) {
        continue;
      }
      toAdd.add(s);
    }
    if (toAdd.isEmpty) return 0;
    _userModified = true;
    final next = <SavedUiStyle>[...state, ...toAdd];
    state = next;
    unawaited(_persistCustom(next));
    return toAdd.length;
  }
}

final savedStylesProvider =
    NotifierProvider<SavedStylesNotifier, List<SavedUiStyle>>(
      SavedStylesNotifier.new,
    );

class AppearanceNotifier extends Notifier<AppearanceSettings> {
  static const _fileName = 'opendeck_appearance.json';
  bool _hydrated = false;
  bool _userModified = false;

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
      if (decoded is Map<String, dynamic> && ref.mounted && !_userModified) {
        var loaded = AppearanceSettings.fromJson(decoded);
        // Upgrade untouched legacy OpenDeck Neon v3/v4 default colors to v2.0 velvet-obsidian palette.
        if (decoded['format'] != AppearanceSettings.storageFormat &&
            loaded.accentColor == const Color(0xFF8B5CF6) &&
            loaded.secondaryColor == const Color(0xFF06B6D4) &&
            loaded.customCanvasColor == const Color(0xFF0C0E16) &&
            loaded.customSurfaceColor == const Color(0xFF141826)) {
          loaded = loaded.copyWith(
            customCanvasColor: const Color(0xFF080A12),
            customSurfaceColor: const Color(0xFF121625),
            customBorderColor: const Color(0xFF2E3556),
            cardRadius: 20,
            buttonRadius: 14,
            glowIntensity: 1.15,
            borderOpacity: 0.78,
            glassOpacity: 0.80,
          );
        }
        state = loaded;
        // Persist migrated format so legacy configs stay upgraded.
        if (decoded['format'] != AppearanceSettings.storageFormat) {
          unawaited(_saveToDisk(loaded));
        }
      }
    } catch (_) {}
  }

  void _update(AppearanceSettings next) {
    _userModified = true;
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
    Color? elevated,
    Color? border,
    Color? text,
    Color? secondaryText,
  }) {
    _update(
      state.copyWith(
        accentId: accent != null || secondary != null ? 'custom' : null,
        accentColor: accent,
        secondaryColor: secondary,
        customCanvasColor: canvas,
        customSurfaceColor: surface,
        customElevatedColor: elevated,
        customBorderColor: border,
        customTextColor: text,
        customSecondaryTextColor: secondaryText,
      ),
    );
  }

  void setBorderWidth(double width) =>
      _update(state.copyWith(borderWidth: width.clamp(0.5, 2.5)));

  void setMiniPlayerHeight(double height) =>
      _update(state.copyWith(miniPlayerHeight: height.clamp(50.0, 76.0)));

  void setUiScale(UiScalePreset scale) =>
      _update(state.copyWith(uiScale: scale, uiScaleFactor: scale.textScale));

  void setUiScaleFactor(double factor) =>
      _update(state.copyWith(uiScaleFactor: factor.clamp(0.80, 1.20)));

  void setCardRadius(double radius) =>
      _update(state.copyWith(cardRadius: radius.clamp(0.0, 28.0)));

  void setButtonRadius(double radius) =>
      _update(state.copyWith(buttonRadius: radius.clamp(0.0, 24.0)));

  void setSidebarWidth(double width) =>
      _update(state.copyWith(sidebarWidth: width.clamp(148.0, 244.0)));

  void setGlowIntensity(double intensity) =>
      _update(state.copyWith(glowIntensity: intensity.clamp(0.0, 1.8)));

  void setBorderOpacity(double opacity) =>
      _update(state.copyWith(borderOpacity: opacity.clamp(0.0, 1.0)));

  void setCoverShape(CoverArtShape shape) =>
      _update(state.copyWith(coverShape: shape));

  void setAmbientGradient(bool enabled) =>
      _update(state.copyWith(ambientGradient: enabled));

  void setDensity(UiDensity density) =>
      _update(state.copyWith(density: density));

  void setAnimationScale(double scale) =>
      _update(state.copyWith(animationScale: scale.clamp(0.0, 1.6)));

  void setShowFftVisualizer(bool show) =>
      _update(state.copyWith(showFftVisualizer: show));

  void setFftStyle(FftVisualizerStyle style) =>
      _update(state.copyWith(fftStyle: style));

  void setFftBarCount(int count) =>
      _update(state.copyWith(fftBarCount: count.clamp(16, 48)));

  void setFftSensitivity(double sensitivity) =>
      _update(state.copyWith(fftSensitivity: sensitivity.clamp(0.5, 2.0)));

  void setCoverSize(double size) =>
      _update(state.copyWith(coverSize: size.clamp(170.0, 248.0)));

  void setCoverBounce(bool bounce) =>
      _update(state.copyWith(coverBounce: bounce));

  void setShowPlayerBadges(bool show) =>
      _update(state.copyWith(showPlayerBadges: show));

  void setShowTrackTags(bool show) =>
      _update(state.copyWith(showTrackTags: show));

  void setGlassOpacity(double opacity) =>
      _update(state.copyWith(glassOpacity: opacity.clamp(0.45, 1.0)));

  void setCompactMiniPlayer(bool compact) =>
      _update(state.copyWith(compactMiniPlayer: compact));

  void setBackgroundStyle(AppBackgroundStyle style) => _update(
    state.copyWith(
      backgroundStyle: style,
      ambientGradient: style == AppBackgroundStyle.solid
          ? state.ambientGradient
          : true,
    ),
  );

  void setSurfaceStyle(AppSurfaceStyle style) =>
      _update(state.copyWith(surfaceStyle: style));

  void setMiniPlayerStyle(MiniPlayerStyle style) =>
      _update(state.copyWith(miniPlayerStyle: style));

  void setPlayerLayoutStyle(PlayerLayoutStyle style) =>
      _update(state.copyWith(playerLayoutStyle: style));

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
    final elevated =
        appearance.customElevatedColor ??
        (appearance.customSurfaceColor != null
            ? Color.lerp(surface, Colors.white, 0.06)!
            : defaultTokens.surfaceElevated);
    final textPrimary = appearance.customTextColor ?? defaultTokens.textPrimary;
    final textSecondary =
        appearance.customSecondaryTextColor ??
        (appearance.customTextColor != null
            ? textPrimary.withValues(alpha: 0.65)
            : defaultTokens.textSecondary);

    final baseTokens = defaultTokens.copyWith(
      canvas: appearance.customCanvasColor ?? defaultTokens.canvas,
      surface: surface,
      surfaceElevated: elevated,
      surfaceGlass: surface.withValues(alpha: appearance.glassOpacity),
      borderSubtle: appearance.customBorderColor ?? defaultTokens.borderSubtle,
      textPrimary: textPrimary,
      textSecondary: textSecondary,
      accent: appearance.accentColor,
      accentSecondary: appearance.secondaryColor,
      miniPlayerHeight: appearance.compactMiniPlayer
          ? 52
          : appearance.miniPlayerHeight,
      cardRadius: appearance.cardRadius,
      buttonRadius: appearance.buttonRadius,
      sidebarWidth: appearance.sidebarWidth,
      glowIntensity: appearance.glowIntensity,
      borderOpacity: appearance.borderOpacity,
      animationScale: appearance.animationScale,
      fftStyle: appearance.fftStyle,
      fftBarCount: appearance.fftBarCount,
      coverShape: appearance.coverShape,
      ambientGradient: appearance.ambientGradient,
      density: appearance.density,
      fftSensitivity: appearance.fftSensitivity,
      coverSize: appearance.coverSize,
      coverBounce: appearance.coverBounce,
      showPlayerBadges: appearance.showPlayerBadges,
      showTrackTags: appearance.showTrackTags,
      glassOpacity: appearance.glassOpacity,
      backgroundStyle: appearance.backgroundStyle,
      surfaceStyle: appearance.surfaceStyle,
      miniPlayerStyle: appearance.miniPlayerStyle,
      playerLayoutStyle: appearance.playerLayoutStyle,
    );

    final customService = DarkUiThemeService(
      darkTokens: mode == AppThemeMode.dark ? baseTokens : DesignTokens.dark,
      amoledTokens: mode == AppThemeMode.amoled
          ? baseTokens
          : DesignTokens.amoled,
    );
    return customService.buildTheme(mode);
  }
}
