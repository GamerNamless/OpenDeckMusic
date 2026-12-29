import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'core/di/kernel_provider.dart';
import 'core/router/app_router.dart';
import 'core/theme/app_theme.dart';

class OpenDeckMusicApp extends ConsumerWidget {
  const OpenDeckMusicApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final router = ref.watch(appRouterProvider);
    final appearance = ref.watch(appearanceProvider);
    final kernelAsync = ref.watch(kernelProvider);
    final themeService = kernelAsync.value?.context.tryGet<UiThemeService>(
      UiThemeService.serviceName,
    );

    return MaterialApp.router(
      title: 'OpenDeck Music',
      debugShowCheckedModeBanner: false,
      themeMode: ThemeMode.dark,
      darkTheme: AppTheme.build(
        appearance.mode,
        pluginService: themeService,
        appearance: appearance,
      ),
      themeAnimationDuration: Duration(
        milliseconds: (360 * appearance.animationScale).round(),
      ),
      themeAnimationCurve: Curves.easeInOutCubic,
      builder: (context, child) {
        final mq = MediaQuery.of(context);
        return MediaQuery(
          data: mq.copyWith(
            textScaler: TextScaler.linear(appearance.uiScaleFactor),
          ),
          child: child ?? const SizedBox.shrink(),
        );
      },
      routerConfig: router,
    );
  }
}
