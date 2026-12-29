import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import '../../../core/router/app_router.dart';
import '../../../core/theme/app_theme.dart';
import '../../../shared/widgets/opendeck_logo.dart';

/// Disabled by default so headless widget tests are never intercepted by the
/// first-launch welcome dialog. `main.dart` overrides this to `true`.
final allowOnboardingProvider = Provider<bool>((ref) => false);

const _onboardingFileName = 'opendeck_onboarding_done.json';

Future<File?> _resolveOnboardingFile() async {
  try {
    final dir = await getApplicationSupportDirectory();
    return File('${dir.path}${Platform.pathSeparator}$_onboardingFileName');
  } catch (_) {
    return null;
  }
}

/// Checks persisted state and shows a lightweight 1-step welcome dialog once
/// on the very first app launch.
Future<void> maybeShowOnboardingDialog(
  BuildContext context,
  WidgetRef ref,
) async {
  if (!ref.read(allowOnboardingProvider)) return;
  final file = await _resolveOnboardingFile();
  if (file != null && file.existsSync()) return;
  if (!context.mounted) return;

  final openAuth = await showDialog<bool>(
    context: context,
    barrierDismissible: true,
    builder: (ctx) => _OnboardingDialog(ref: ref),
  );

  try {
    if (file != null) {
      if (!file.parent.existsSync()) file.parent.createSync(recursive: true);
      file.writeAsStringSync(
        jsonEncode(<String, Object?>{
          'completed': true,
          'completedAt': DateTime.now().toUtc().toIso8601String(),
          'version': '2.0.0',
        }),
        flush: true,
      );
    }
  } catch (_) {}

  if (openAuth == true && context.mounted) {
    context.push(AppRoutes.auth);
  }
}

class _OnboardingDialog extends StatefulWidget {
  const _OnboardingDialog({required this.ref});
  final WidgetRef ref;

  @override
  State<_OnboardingDialog> createState() => _OnboardingDialogState();
}

class _OnboardingDialogState extends State<_OnboardingDialog> {
  String _selectedId = 'builtin_opendeck_neon';

  static const _quickStyleIds = <String>[
    'builtin_opendeck_neon',
    'builtin_apple_samsung',
    'builtin_ocean_glass',
  ];

  void _applyStyle(SavedUiStyle style) {
    setState(() => _selectedId = style.id);
    widget.ref.read(appearanceProvider.notifier).applySettings(style.settings);
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final styles = SavedUiStyle.builtIns
        .where((s) => _quickStyleIds.contains(s.id))
        .toList();

    return AlertDialog(
      key: const Key('onboarding-dialog'),
      title: Row(
        children: [
          const OpenDeckLogo(size: 32),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('Добро пожаловать в OpenDeck 2.0'),
                Text(
                  'Музыка без границ и рекламы',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Выберите стартовый стиль интерфейса (можно поменять в любой момент в Настройках):',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            for (final style in styles) ...[
              InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: () => _applyStyle(style),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  margin: const EdgeInsets.only(bottom: 8),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(14),
                    color: _selectedId == style.id
                        ? tokens.accent.withValues(alpha: 0.14)
                        : tokens.surfaceElevated,
                    border: Border.all(
                      color: _selectedId == style.id
                          ? tokens.accent
                          : tokens.borderSubtle,
                      width: _selectedId == style.id ? 1.5 : 1.0,
                    ),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 24,
                        height: 24,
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
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          style.name,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ),
                      if (_selectedId == style.id)
                        Icon(
                          Icons.check_circle_rounded,
                          size: 18,
                          color: tokens.accent,
                        ),
                    ],
                  ),
                ),
              ),
            ],
            const SizedBox(height: 4),
            Text(
              'Совет: Яндекс.Музыка, Spotify, YouTube Music, локальные папки и онлайн-радио работают в единой волне.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('Подключить сервисы'),
        ),
        FilledButton(
          key: const Key('onboarding-start-btn'),
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Начать'),
        ),
      ],
    );
  }
}
