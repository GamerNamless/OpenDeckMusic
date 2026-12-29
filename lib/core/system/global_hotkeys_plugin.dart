import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:opendeck_kernel/kernel.dart';

import 'background_mode.dart';

/// Kernel module controlling OS global media hotkeys (`system:hotkeys`).
/// Backed by native Win32 `RegisterHotKey` on Windows (`VK_MEDIA_*` and
/// `Ctrl+Alt+Space/Right/Left/M`).
class GlobalHotkeysPlugin implements Plugin {
  GlobalHotkeysPlugin({this.onToggle});

  static const pluginId = 'system:hotkeys';
  static const serviceName = 'system:hotkeys';

  final void Function(bool enabled)? onToggle;

  @override
  String get id => pluginId;

  @override
  String get version => '1.0.0';

  @override
  Future<void> apply(AppContext ctx) async {
    final enabled = ctx.configValue<bool>('enabled', true) ?? true;
    ctx.effect(() {
      onToggle?.call(enabled);
      ctx.provide<bool>(serviceName, enabled);
      ctx.onDispose(() => onToggle?.call(false));
    });
  }

  @override
  Future<void> dispose() async {}
}

final globalHotkeysToggleProvider = Provider<void Function(bool)>((ref) {
  final notifier = ref.read(backgroundModeProvider.notifier);
  return (bool enabled) => notifier.setGlobalHotkeysEnabled(enabled);
});

/// Helper descriptor for displaying active desktop hotkeys inside Settings.
@immutable
class HotkeyLegendItem {
  const HotkeyLegendItem(this.combo, this.description);
  final String combo;
  final String description;

  static const List<HotkeyLegendItem> defaults = <HotkeyLegendItem>[
    HotkeyLegendItem('Media Play/Pause / Ctrl+Alt+Space', 'Пауза / старт'),
    HotkeyLegendItem('Media Next / Ctrl+Alt+→', 'Следующий трек'),
    HotkeyLegendItem('Media Prev / Ctrl+Alt+←', 'Предыдущий трек'),
    HotkeyLegendItem('Ctrl+Alt+M', 'Выключить / включить звук'),
    HotkeyLegendItem('Ctrl+K / Ctrl+F', 'Волна / Поиск в медиатеке'),
  ];
}
