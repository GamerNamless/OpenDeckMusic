import 'package:material_ui/material_ui.dart';
import 'package:opendeck_kernel/kernel.dart';

/// Supported dark visual modes matching the minimalist Yandex Music / Spotify spec.
enum AppThemeMode {
  dark('Тёмная'),
  amoled('AMOLED-чёрная');

  const AppThemeMode(this.label);
  final String label;
}

/// Visual styles supported by the 60 FPS Rust FFT visualizer.
enum FftVisualizerStyle {
  bars('Столбцы'),
  mirror('Зеркало'),
  dots('Неон-точки');

  const FftVisualizerStyle(this.label);
  final String label;
}

/// Design tokens exposed through [ThemeExtension] and provided by `ui:theme_*` plugins.
@immutable
class DesignTokens extends ThemeExtension<DesignTokens> {
  const DesignTokens({
    required this.canvas,
    required this.surface,
    required this.surfaceElevated,
    required this.surfaceGlass,
    required this.borderSubtle,
    required this.textPrimary,
    required this.textSecondary,
    required this.accent,
    required this.accentSecondary,
    required this.miniPlayerHeight,
    this.cardRadius = 13,
    this.buttonRadius = 11,
    this.sidebarWidth = 180,
    this.glowIntensity = 1.0,
    this.animationScale = 1.0,
    this.fftStyle = FftVisualizerStyle.bars,
    this.fftBarCount = 32,
  });

  final Color canvas;
  final Color surface;
  final Color surfaceElevated;
  final Color surfaceGlass;
  final Color borderSubtle;
  final Color textPrimary;
  final Color textSecondary;
  final Color accent;
  final Color accentSecondary;
  final double miniPlayerHeight;
  final double cardRadius;
  final double buttonRadius;
  final double sidebarWidth;
  final double glowIntensity;
  final double animationScale;
  final FftVisualizerStyle fftStyle;
  final int fftBarCount;

  static const dark = DesignTokens(
    canvas: Color(0xFF0E0F12),
    surface: Color(0xFF16181D),
    surfaceElevated: Color(0xFF1F222A),
    surfaceGlass: Color(0xCC1A1D24),
    borderSubtle: Color(0xFF282C36),
    textPrimary: Color(0xFFF5F6F8),
    textSecondary: Color(0xFF9BA1AE),
    accent: Color(0xFFFFD646),
    accentSecondary: Color(0xFF1ED760),
    miniPlayerHeight: 60,
  );

  static const amoled = DesignTokens(
    canvas: Color(0xFF000000),
    surface: Color(0xFF0A0B0E),
    surfaceElevated: Color(0xFF14161B),
    surfaceGlass: Color(0xD90C0E12),
    borderSubtle: Color(0xFF1F222A),
    textPrimary: Color(0xFFFFFFFF),
    textSecondary: Color(0xFF8E95A3),
    accent: Color(0xFFFFD646),
    accentSecondary: Color(0xFF1ED760),
    miniPlayerHeight: 60,
  );

  @override
  DesignTokens copyWith({
    Color? canvas,
    Color? surface,
    Color? surfaceElevated,
    Color? surfaceGlass,
    Color? borderSubtle,
    Color? textPrimary,
    Color? textSecondary,
    Color? accent,
    Color? accentSecondary,
    double? miniPlayerHeight,
    double? cardRadius,
    double? buttonRadius,
    double? sidebarWidth,
    double? glowIntensity,
    double? animationScale,
    FftVisualizerStyle? fftStyle,
    int? fftBarCount,
  }) {
    return DesignTokens(
      canvas: canvas ?? this.canvas,
      surface: surface ?? this.surface,
      surfaceElevated: surfaceElevated ?? this.surfaceElevated,
      surfaceGlass: surfaceGlass ?? this.surfaceGlass,
      borderSubtle: borderSubtle ?? this.borderSubtle,
      textPrimary: textPrimary ?? this.textPrimary,
      textSecondary: textSecondary ?? this.textSecondary,
      accent: accent ?? this.accent,
      accentSecondary: accentSecondary ?? this.accentSecondary,
      miniPlayerHeight: miniPlayerHeight ?? this.miniPlayerHeight,
      cardRadius: cardRadius ?? this.cardRadius,
      buttonRadius: buttonRadius ?? this.buttonRadius,
      sidebarWidth: sidebarWidth ?? this.sidebarWidth,
      glowIntensity: glowIntensity ?? this.glowIntensity,
      animationScale: animationScale ?? this.animationScale,
      fftStyle: fftStyle ?? this.fftStyle,
      fftBarCount: fftBarCount ?? this.fftBarCount,
    );
  }

  @override
  DesignTokens lerp(ThemeExtension<DesignTokens>? other, double t) {
    if (other is! DesignTokens) return this;
    return DesignTokens(
      canvas: Color.lerp(canvas, other.canvas, t)!,
      surface: Color.lerp(surface, other.surface, t)!,
      surfaceElevated: Color.lerp(surfaceElevated, other.surfaceElevated, t)!,
      surfaceGlass: Color.lerp(surfaceGlass, other.surfaceGlass, t)!,
      borderSubtle: Color.lerp(borderSubtle, other.borderSubtle, t)!,
      textPrimary: Color.lerp(textPrimary, other.textPrimary, t)!,
      textSecondary: Color.lerp(textSecondary, other.textSecondary, t)!,
      accent: Color.lerp(accent, other.accent, t)!,
      accentSecondary: Color.lerp(accentSecondary, other.accentSecondary, t)!,
      miniPlayerHeight:
          miniPlayerHeight + (other.miniPlayerHeight - miniPlayerHeight) * t,
      cardRadius: cardRadius + (other.cardRadius - cardRadius) * t,
      buttonRadius: buttonRadius + (other.buttonRadius - buttonRadius) * t,
      sidebarWidth: sidebarWidth + (other.sidebarWidth - sidebarWidth) * t,
      glowIntensity: glowIntensity + (other.glowIntensity - glowIntensity) * t,
      animationScale:
          animationScale + (other.animationScale - animationScale) * t,
      fftStyle: t < 0.5 ? fftStyle : other.fftStyle,
      fftBarCount: t < 0.5 ? fftBarCount : other.fftBarCount,
    );
  }
}

/// Service contract exposed by `ui:theme_*` plugins on `AppContext` (`ui:theme`).
abstract interface class UiThemeService {
  static const serviceName = 'ui:theme';

  String get themeId;
  DesignTokens tokensFor(AppThemeMode mode);
  ThemeData buildTheme(AppThemeMode mode);
}

class DarkUiThemeService implements UiThemeService {
  const DarkUiThemeService({
    this.darkTokens = DesignTokens.dark,
    this.amoledTokens = DesignTokens.amoled,
  });

  final DesignTokens darkTokens;
  final DesignTokens amoledTokens;

  @override
  String get themeId => UiThemeDarkPlugin.pluginId;

  @override
  DesignTokens tokensFor(AppThemeMode mode) => switch (mode) {
    AppThemeMode.dark => darkTokens,
    AppThemeMode.amoled => amoledTokens,
  };

  @override
  ThemeData buildTheme(AppThemeMode mode) {
    final tokens = tokensFor(mode);
    final colorScheme = ColorScheme.dark(
      primary: tokens.accent,
      onPrimary: const Color(0xFF101114),
      secondary: tokens.accentSecondary,
      onSecondary: const Color(0xFF0A0B0D),
      surface: tokens.surface,
      onSurface: tokens.textPrimary,
      surfaceContainerHighest: tokens.surfaceElevated,
      outline: tokens.borderSubtle,
      outlineVariant: tokens.borderSubtle,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      visualDensity: const VisualDensity(horizontal: -1, vertical: -1),
      colorScheme: colorScheme,
      scaffoldBackgroundColor: tokens.canvas,
      canvasColor: tokens.canvas,
      dividerColor: tokens.borderSubtle,
      extensions: [tokens],
      appBarTheme: AppBarTheme(
        backgroundColor: tokens.canvas,
        foregroundColor: tokens.textPrimary,
        toolbarHeight: 50,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: TextStyle(
          color: tokens.textPrimary,
          fontSize: 18,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.35,
        ),
      ),
      cardTheme: CardThemeData(
        color: tokens.surface,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(tokens.cardRadius),
          side: BorderSide(color: tokens.borderSubtle, width: 1),
        ),
      ),
      chipTheme: ChipThemeData(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        labelPadding: const EdgeInsets.symmetric(horizontal: 4),
        labelStyle: TextStyle(fontSize: 12, color: tokens.textPrimary),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(
            (tokens.buttonRadius - 1).clamp(4.0, 24.0),
          ),
          side: BorderSide(color: tokens.borderSubtle),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(tokens.buttonRadius),
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(tokens.buttonRadius),
          ),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        hintStyle: TextStyle(fontSize: 13, color: tokens.textSecondary),
      ),
      listTileTheme: const ListTileThemeData(
        dense: true,
        visualDensity: VisualDensity(horizontal: -1, vertical: -1),
        minVerticalPadding: 4,
      ),
      navigationBarTheme: NavigationBarThemeData(
        height: 60,
        backgroundColor: tokens.surface,
        indicatorColor: tokens.accent.withValues(alpha: 0.16),
        iconTheme: WidgetStateProperty.resolveWith((states) {
          final isSelected = states.contains(WidgetState.selected);
          return IconThemeData(
            size: 20,
            color: isSelected ? tokens.accent : tokens.textSecondary,
          );
        }),
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          final isSelected = states.contains(WidgetState.selected);
          return TextStyle(
            fontSize: 11,
            fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
            color: isSelected ? tokens.textPrimary : tokens.textSecondary,
          );
        }),
      ),
      navigationRailTheme: NavigationRailThemeData(
        backgroundColor: tokens.surface,
        indicatorColor: tokens.accent.withValues(alpha: 0.16),
        selectedIconTheme: IconThemeData(color: tokens.accent, size: 20),
        unselectedIconTheme: IconThemeData(
          color: tokens.textSecondary,
          size: 20,
        ),
        selectedLabelTextStyle: TextStyle(
          color: tokens.textPrimary,
          fontWeight: FontWeight.w600,
          fontSize: 12.5,
        ),
        unselectedLabelTextStyle: TextStyle(
          color: tokens.textSecondary,
          fontWeight: FontWeight.w500,
          fontSize: 12.5,
        ),
      ),
      textTheme: TextTheme(
        headlineMedium: TextStyle(
          color: tokens.textPrimary,
          fontSize: 22,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.5,
        ),
        titleLarge: TextStyle(
          color: tokens.textPrimary,
          fontSize: 18,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.3,
        ),
        titleMedium: TextStyle(
          color: tokens.textPrimary,
          fontSize: 14.5,
          fontWeight: FontWeight.w600,
        ),
        bodyMedium: TextStyle(
          color: tokens.textPrimary,
          fontSize: 13.5,
          height: 1.35,
        ),
        bodySmall: TextStyle(
          color: tokens.textSecondary,
          fontSize: 12,
          height: 1.3,
        ),
      ),
    );
  }
}

/// Plugin `ui:theme_dark` providing [UiThemeService] (`ThemeData` + `DesignTokens`).
class UiThemeDarkPlugin implements Plugin {
  static const pluginId = 'ui:theme_dark';

  @override
  String get id => pluginId;

  @override
  String get version => '0.1.0';

  @override
  Future<void> apply(AppContext ctx) async {
    ctx.provide<UiThemeService>(
      UiThemeService.serviceName,
      const DarkUiThemeService(),
    );
  }

  @override
  Future<void> dispose() async {}
}
