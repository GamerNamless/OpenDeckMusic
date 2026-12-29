import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/audio/equalizer_plugin.dart';
import '../../../core/theme/app_theme.dart';

/// Opens the 10-band EQ & ReplayGain panel as a modal bottom sheet/dialog
/// directly from the full-screen player (no extra tab clutter).
Future<void> showEqualizerSheet(BuildContext context) {
  final tokens = context.tokens;
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: tokens.surfaceElevated,
    isScrollControlled: true,
    useSafeArea: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (ctx) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 680),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Icon(Icons.graphic_eq_rounded, color: tokens.accent),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Эквалайзер и звук',
                      style: Theme.of(ctx).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(ctx).pop(),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              const EqualizerPanel(embedded: true),
            ],
          ),
        ),
      ),
    ),
  );
}

/// Reusable 10-band EQ panel shared by Full Player sheet and Settings -> Звук.
class EqualizerPanel extends ConsumerWidget {
  const EqualizerPanel({super.key, this.embedded = false});

  final bool embedded;

  static String _freqLabel(int hz) =>
      hz >= 1000 ? '${hz ~/ 1000}к' : '$hz';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = context.tokens;
    final eq = ref.watch(equalizerControllerProvider);
    final ctrl = ref.read(equalizerControllerProvider.notifier);
    final isDesktopMpv = Platform.isWindows || Platform.isLinux;
    final isAndroidEq = Platform.isAndroid;

    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    '10-полосный эквалайзер',
                    style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
                  ),
                  Text(
                    isDesktopMpv
                        ? 'Применяется в реальном времени (libmpv)'
                        : isAndroidEq
                        ? 'Аппаратный Android EQ + LoudnessEnhancer'
                        : 'Настройки сохраняются (DSP на ПК/Android)',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
            Switch(
              key: const Key('eq-enabled-switch'),
              value: eq.enabled,
              onChanged: ctrl.setEnabled,
            ),
          ],
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final preset in EqPreset.presets)
              ChoiceChip(
                key: Key('eq-preset-${preset.id}'),
                visualDensity: VisualDensity.compact,
                label: Text(preset.label),
                selected: eq.presetId == preset.id,
                onSelected: (_) => ctrl.applyPreset(preset),
              ),
          ],
        ),
        const SizedBox(height: 12),
        SwitchListTile(
          key: const Key('eq-normalize-switch'),
          contentPadding: EdgeInsets.zero,
          title: const Text('Выравнивание громкости (ReplayGain / dynaudnorm)'),
          subtitle: const Text(
            'Сглаживает перепады между треками из разных сервисов',
          ),
          value: eq.normalizeLoudness,
          onChanged: ctrl.setNormalizeLoudness,
        ),
        const SizedBox(height: 4),
        Row(
          children: [
            Expanded(
              child: Text(
                'Плавный кроссфейд между треками',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
            const SizedBox(width: 8),
            Text(
              eq.crossfadeSeconds == 0 ? 'Выкл' : '${eq.crossfadeSeconds} сек',
              style: TextStyle(
                fontWeight: FontWeight.w700,
                color: tokens.accent,
                fontSize: 12,
              ),
            ),
          ],
        ),
        Slider(
          key: const Key('eq-crossfade-slider'),
          value: eq.crossfadeSeconds.toDouble().clamp(0, 10),
          min: 0,
          max: 10,
          divisions: 10,
          onChanged: (v) => ctrl.setCrossfadeSeconds(v.round()),
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            Expanded(
              child: Text(
                'Предусиление',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
            const SizedBox(width: 8),
            Text(
              '${eq.preampDb >= 0 ? '+' : ''}${eq.preampDb.toStringAsFixed(1)} дБ',
              style: TextStyle(
                fontWeight: FontWeight.w700,
                color: tokens.accent,
                fontSize: 12,
              ),
            ),
          ],
        ),
        Slider(
          key: const Key('eq-preamp-slider'),
          value: eq.preampDb.clamp(-12, 12),
          min: -12,
          max: 12,
          divisions: 48,
          onChanged: ctrl.setPreamp,
        ),
        const SizedBox(height: 6),
        SizedBox(
          height: 184,
          child: Row(
            children: [
              for (var i = 0; i < EqPreset.bandFrequencies.length; i++)
                Expanded(
                  child: Column(
                    children: [
                      Text(
                        eq.bandGainsDb[i].round() > 0
                            ? '+${eq.bandGainsDb[i].round()}'
                            : '${eq.bandGainsDb[i].round()}',
                        style: TextStyle(
                          fontSize: 10,
                          color: eq.enabled
                              ? tokens.accent
                              : tokens.textSecondary,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Expanded(
                        child: RotatedBox(
                          quarterTurns: 3,
                          child: Slider(
                            value: eq.bandGainsDb[i].clamp(-12, 12),
                            min: -12,
                            max: 12,
                            divisions: 24,
                            onChanged: (v) => ctrl.setBandGain(i, v),
                          ),
                        ),
                      ),
                      Text(
                        _freqLabel(EqPreset.bandFrequencies[i]),
                        style: Theme.of(context).textTheme.bodySmall
                            ?.copyWith(fontSize: 9.5),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ],
    );

    if (embedded) return body;
    return Card(
      key: const Key('settings-equalizer-card'),
      child: Padding(padding: const EdgeInsets.all(14), child: body),
    );
  }
}
