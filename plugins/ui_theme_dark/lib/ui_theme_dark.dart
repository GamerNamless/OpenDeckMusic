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
  auraRing('Бит вокруг обложки'),
  bars('Столбцы'),
  mirror('Зеркало'),
  dots('Неон-точки');

  const FftVisualizerStyle(this.label);
  final String label;
}

/// Cover artwork shape inside FullPlayerScreen.
enum CoverArtShape {
  rounded('Скруглённая'),
  circle('Круг / Винил'),
  square('Квадрат');

  const CoverArtShape(this.label);
  final String label;
}

/// Decorative background rendered behind the responsive app shell.
enum AppBackgroundStyle {
  aurora('Полярное сияние'),
  mesh('Неоновый туман'),
  solid('Однотонный');

  const AppBackgroundStyle(this.label);
  final String label;
}

/// Surface treatment for cards, sheets and toolbars.
enum AppSurfaceStyle {
  solid('Матовые'),
  glass('Стекло'),
  outline('Контурные');

  const AppSurfaceStyle(this.label);
  final String label;
}

/// Presentation of the persistent mini-player.
enum MiniPlayerStyle {
  floating('Плавающий'),
  docked('Встроенный');

  const MiniPlayerStyle(this.label);
  final String label;
}

/// Layout strategy for the full-screen player on wide screens.
enum PlayerLayoutStyle {
  auto('Авто'),
  split('Широкий'),
  compact('Компактный');

  const PlayerLayoutStyle(this.label);
  final String label;
}

/// Global interface density presets.
enum UiDensity {
  compact('Компактная', -1.0),
  comfortable('Удобная', -0.4),
  spacious('Свободная', 0.2);

  const UiDensity(this.label, this.visualOffset);
  final String label;
  final double visualOffset;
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
    this.cardRadius = 14,
    this.buttonRadius = 11,
    this.sidebarWidth = 186,
    this.glowIntensity = 0.85,
    this.animationScale = 1.0,
    this.fftStyle = FftVisualizerStyle.auraRing,
    this.fftBarCount = 32,
    this.coverShape = CoverArtShape.rounded,
    this.ambientGradient = true,
    this.borderOpacity = 0.85,
    this.density = UiDensity.compact,
    this.fftSensitivity = 1.25,
    this.coverSize = 212.0,
    this.coverBounce = true,
    this.showPlayerBadges = true,
    this.showTrackTags = true,
    this.glassOpacity = 0.85,
    this.backgroundStyle = AppBackgroundStyle.aurora,
    this.surfaceStyle = AppSurfaceStyle.glass,
    this.miniPlayerStyle = MiniPlayerStyle.floating,
    this.playerLayoutStyle = PlayerLayoutStyle.auto,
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
  final CoverArtShape coverShape;
  final bool ambientGradient;
  final double borderOpacity;
  final UiDensity density;
  final double fftSensitivity;
  final double coverSize;
  final bool coverBounce;
  final bool showPlayerBadges;
  final bool showTrackTags;
  final double glassOpacity;
  final AppBackgroundStyle backgroundStyle;
  final AppSurfaceStyle surfaceStyle;
  final MiniPlayerStyle miniPlayerStyle;
  final PlayerLayoutStyle playerLayoutStyle;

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
    CoverArtShape? coverShape,
    bool? ambientGradient,
    double? borderOpacity,
    UiDensity? density,
    double? fftSensitivity,
    double? coverSize,
    bool? coverBounce,
    bool? showPlayerBadges,
    bool? showTrackTags,
    double? glassOpacity,
    AppBackgroundStyle? backgroundStyle,
    AppSurfaceStyle? surfaceStyle,
    MiniPlayerStyle? miniPlayerStyle,
    PlayerLayoutStyle? playerLayoutStyle,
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
      coverShape: coverShape ?? this.coverShape,
      ambientGradient: ambientGradient ?? this.ambientGradient,
      borderOpacity: borderOpacity ?? this.borderOpacity,
      density: density ?? this.density,
      fftSensitivity: fftSensitivity ?? this.fftSensitivity,
      coverSize: coverSize ?? this.coverSize,
      coverBounce: coverBounce ?? this.coverBounce,
      showPlayerBadges: showPlayerBadges ?? this.showPlayerBadges,
      showTrackTags: showTrackTags ?? this.showTrackTags,
      glassOpacity: glassOpacity ?? this.glassOpacity,
      backgroundStyle: backgroundStyle ?? this.backgroundStyle,
      surfaceStyle: surfaceStyle ?? this.surfaceStyle,
      miniPlayerStyle: miniPlayerStyle ?? this.miniPlayerStyle,
      playerLayoutStyle: playerLayoutStyle ?? this.playerLayoutStyle,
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
      coverShape: t < 0.5 ? coverShape : other.coverShape,
      ambientGradient: t < 0.5 ? ambientGradient : other.ambientGradient,
      borderOpacity: borderOpacity + (other.borderOpacity - borderOpacity) * t,
      density: t < 0.5 ? density : other.density,
      fftSensitivity:
          fftSensitivity + (other.fftSensitivity - fftSensitivity) * t,
      coverSize: coverSize + (other.coverSize - coverSize) * t,
      coverBounce: t < 0.5 ? coverBounce : other.coverBounce,
      showPlayerBadges: t < 0.5 ? showPlayerBadges : other.showPlayerBadges,
      showTrackTags: t < 0.5 ? showTrackTags : other.showTrackTags,
      glassOpacity: glassOpacity + (other.glassOpacity - glassOpacity) * t,
      backgroundStyle: t < 0.5 ? backgroundStyle : other.backgroundStyle,
      surfaceStyle: t < 0.5 ? surfaceStyle : other.surfaceStyle,
      miniPlayerStyle: t < 0.5 ? miniPlayerStyle : other.miniPlayerStyle,
      playerLayoutStyle: t < 0.5 ? playerLayoutStyle : other.playerLayoutStyle,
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
      onSurfaceVariant: tokens.textSecondary,
      surfaceContainer: tokens.surface,
      surfaceContainerLow: tokens.surfaceGlass,
      surfaceContainerHigh: tokens.surfaceElevated,
      surfaceContainerHighest: tokens.surfaceElevated,
      outline: tokens.borderSubtle,
      outlineVariant: tokens.borderSubtle,
    );

    final effectiveBorder = tokens.borderSubtle.withValues(
      alpha: tokens.borderOpacity.clamp(0.0, 1.0),
    );
    final densityOffset = tokens.density.visualOffset;
    final cardColor = switch (tokens.surfaceStyle) {
      AppSurfaceStyle.solid => tokens.surface,
      AppSurfaceStyle.glass => tokens.surfaceGlass,
      AppSurfaceStyle.outline => tokens.surface.withValues(alpha: 0.28),
    };
    final controlColor = switch (tokens.surfaceStyle) {
      AppSurfaceStyle.solid => tokens.surface,
      AppSurfaceStyle.glass => tokens.surfaceGlass,
      AppSurfaceStyle.outline => Colors.transparent,
    };

    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      visualDensity: VisualDensity(
        horizontal: densityOffset,
        vertical: densityOffset,
      ),
      colorScheme: colorScheme,
      scaffoldBackgroundColor: tokens.canvas,
      canvasColor: tokens.canvas,
      dividerColor: effectiveBorder,
      extensions: [tokens],
      appBarTheme: AppBarTheme(
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        foregroundColor: tokens.textPrimary,
        toolbarHeight: 54,
        centerTitle: false,
        titleTextStyle: TextStyle(
          color: tokens.textPrimary,
          fontSize: 21,
          fontWeight: FontWeight.w800,
          letterSpacing: -0.6,
        ),
      ),
      cardTheme: CardThemeData(
        color: cardColor,
        surfaceTintColor: Colors.transparent,
        elevation: tokens.surfaceStyle == AppSurfaceStyle.glass ? 1 : 0,
        shadowColor: Colors.black.withValues(
          alpha: (0.34 * tokens.glowIntensity.clamp(0.0, 1.0)),
        ),
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(tokens.cardRadius),
          side: BorderSide(
            color: tokens.surfaceStyle == AppSurfaceStyle.outline
                ? tokens.accent.withValues(alpha: 0.24)
                : tokens.surfaceStyle == AppSurfaceStyle.glass
                ? Color.lerp(
                    effectiveBorder,
                    Colors.white.withValues(alpha: 0.14),
                    0.35,
                  )!
                : effectiveBorder,
            width: tokens.surfaceStyle == AppSurfaceStyle.outline ? 1.2 : 1,
          ),
        ),
      ),
      chipTheme: ChipThemeData(
        showCheckmark: false,
        backgroundColor: controlColor,
        selectedColor: tokens.accent.withValues(alpha: 0.18),
        secondarySelectedColor: tokens.accent.withValues(alpha: 0.18),
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 4),
        labelPadding: const EdgeInsets.symmetric(horizontal: 4),
        iconTheme: IconThemeData(size: 16, color: tokens.accent),
        labelStyle: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: tokens.textPrimary,
        ),
        secondaryLabelStyle: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: tokens.accent,
        ),
        side: WidgetStateBorderSide.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return BorderSide(
            color: selected
                ? tokens.accent.withValues(alpha: 0.75)
                : effectiveBorder,
            width: selected ? 1.2 : 1.0,
          );
        }),
        shape: const StadiumBorder(),
      ),
      sliderTheme: SliderThemeData(
        trackHeight: 4.5,
        thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7.0),
        overlayShape: const RoundSliderOverlayShape(overlayRadius: 16),
        activeTrackColor: tokens.accent,
        inactiveTrackColor: effectiveBorder,
        thumbColor: tokens.accent,
        overlayColor: tokens.accent.withValues(alpha: 0.18),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.disabled)) {
            return tokens.textSecondary.withValues(alpha: 0.45);
          }
          return states.contains(WidgetState.selected)
              ? const Color(0xFF0E1016)
              : tokens.textPrimary.withValues(alpha: 0.85);
        }),
        trackColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return tokens.accent;
          }
          return tokens.surfaceElevated;
        }),
        trackOutlineColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return tokens.accent.withValues(alpha: 0.8);
          }
          return effectiveBorder;
        }),
        trackOutlineWidth: const WidgetStatePropertyAll(1.2),
        splashRadius: 18,
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          backgroundColor: WidgetStateProperty.resolveWith((states) {
            return states.contains(WidgetState.selected)
                ? tokens.accent.withValues(alpha: 0.18)
                : controlColor;
          }),
          foregroundColor: WidgetStateProperty.resolveWith((states) {
            return states.contains(WidgetState.selected)
                ? tokens.accent
                : tokens.textPrimary;
          }),
          side: WidgetStateProperty.resolveWith((states) {
            return BorderSide(
              color: states.contains(WidgetState.selected)
                  ? tokens.accent.withValues(alpha: 0.7)
                  : effectiveBorder,
            );
          }),
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(tokens.buttonRadius),
            ),
          ),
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
          side: BorderSide(color: effectiveBorder),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(tokens.buttonRadius),
          ),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        isDense: true,
        filled: true,
        fillColor: controlColor,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 12,
        ),
        hintStyle: TextStyle(fontSize: 13, color: tokens.textSecondary),
        prefixIconColor: tokens.textSecondary,
        suffixIconColor: tokens.textSecondary,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(tokens.buttonRadius + 2),
          borderSide: BorderSide(color: effectiveBorder),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(tokens.buttonRadius + 2),
          borderSide: BorderSide(color: effectiveBorder),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(tokens.buttonRadius + 2),
          borderSide: BorderSide(color: tokens.accent, width: 1.4),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(tokens.buttonRadius + 2),
          borderSide: const BorderSide(color: Color(0xFFFF6B6B)),
        ),
      ),
      listTileTheme: ListTileThemeData(
        dense: true,
        visualDensity: const VisualDensity(horizontal: -1, vertical: -1),
        minVerticalPadding: 4,
        iconColor: tokens.textSecondary,
        textColor: tokens.textPrimary,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(tokens.cardRadius),
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        height: 60,
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        indicatorColor: tokens.accent.withValues(alpha: 0.18),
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
        backgroundColor: Colors.transparent,
        indicatorColor: tokens.accent.withValues(alpha: 0.18),
        indicatorShape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(tokens.buttonRadius + 3),
        ),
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
      dialogTheme: DialogThemeData(
        backgroundColor: tokens.surfaceElevated,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(tokens.cardRadius + 8),
          side: BorderSide(color: effectiveBorder),
        ),
        titleTextStyle: TextStyle(
          color: tokens.textPrimary,
          fontSize: 18,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.3,
        ),
        contentTextStyle: TextStyle(
          color: tokens.textSecondary,
          fontSize: 13.5,
          height: 1.4,
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: tokens.surfaceElevated,
        modalBackgroundColor: tokens.surfaceElevated,
        surfaceTintColor: Colors.transparent,
        showDragHandle: true,
        dragHandleColor: tokens.textSecondary.withValues(alpha: 0.45),
        shape: RoundedRectangleBorder(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
          side: BorderSide(color: effectiveBorder),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: tokens.surfaceElevated,
        contentTextStyle: TextStyle(
          color: tokens.textPrimary,
          fontSize: 13,
          fontWeight: FontWeight.w500,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(tokens.buttonRadius + 4),
          side: BorderSide(color: effectiveBorder),
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: tokens.surfaceElevated,
        surfaceTintColor: Colors.transparent,
        elevation: 8,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(tokens.cardRadius),
          side: BorderSide(color: effectiveBorder),
        ),
      ),
      dividerTheme: DividerThemeData(
        color: effectiveBorder,
        thickness: 1,
        space: 1,
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: tokens.accent,
        linearTrackColor: effectiveBorder,
        circularTrackColor: effectiveBorder,
      ),
      scrollbarTheme: ScrollbarThemeData(
        thickness: const WidgetStatePropertyAll(4),
        radius: const Radius.circular(8),
        thumbColor: WidgetStatePropertyAll(
          tokens.textSecondary.withValues(alpha: 0.35),
        ),
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: tokens.surfaceElevated,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: effectiveBorder),
        ),
        textStyle: TextStyle(
          color: tokens.textPrimary,
          fontSize: 11.5,
          fontWeight: FontWeight.w500,
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          textStyle: const TextStyle(fontWeight: FontWeight.w600),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(tokens.buttonRadius),
          ),
        ),
      ),
      textTheme: TextTheme(
        displaySmall: TextStyle(
          color: tokens.textPrimary,
          fontSize: 32,
          fontWeight: FontWeight.w800,
          letterSpacing: -1.0,
          height: 1.08,
        ),
        headlineMedium: TextStyle(
          color: tokens.textPrimary,
          fontSize: 22,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.5,
        ),
        headlineSmall: TextStyle(
          color: tokens.textPrimary,
          fontSize: 20,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.4,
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
        titleSmall: TextStyle(
          color: tokens.textPrimary,
          fontSize: 13,
          fontWeight: FontWeight.w600,
        ),
        bodyLarge: TextStyle(
          color: tokens.textPrimary,
          fontSize: 15,
          height: 1.4,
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
        labelLarge: TextStyle(
          color: tokens.textPrimary,
          fontSize: 13,
          fontWeight: FontWeight.w600,
        ),
        labelMedium: TextStyle(
          color: tokens.textSecondary,
          fontSize: 11.5,
          fontWeight: FontWeight.w500,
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
