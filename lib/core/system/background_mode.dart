import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

/// Persistent settings for background playback & Windows System Tray integration.
@immutable
class BackgroundModeSettings {
  const BackgroundModeSettings({
    this.keepRunningInBackground = true,
    this.minimizeToTrayOnClose = true,
    this.showTrayTrackTooltip = true,
  });

  final bool keepRunningInBackground;
  final bool minimizeToTrayOnClose;
  final bool showTrayTrackTooltip;

  BackgroundModeSettings copyWith({
    bool? keepRunningInBackground,
    bool? minimizeToTrayOnClose,
    bool? showTrayTrackTooltip,
  }) {
    return BackgroundModeSettings(
      keepRunningInBackground:
          keepRunningInBackground ?? this.keepRunningInBackground,
      minimizeToTrayOnClose:
          minimizeToTrayOnClose ?? this.minimizeToTrayOnClose,
      showTrayTrackTooltip: showTrayTrackTooltip ?? this.showTrayTrackTooltip,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'keepRunningInBackground': keepRunningInBackground,
    'minimizeToTrayOnClose': minimizeToTrayOnClose,
    'showTrayTrackTooltip': showTrayTrackTooltip,
  };

  factory BackgroundModeSettings.fromJson(Map<String, dynamic> json) {
    return BackgroundModeSettings(
      keepRunningInBackground:
          (json['keepRunningInBackground'] as bool?) ?? true,
      minimizeToTrayOnClose: (json['minimizeToTrayOnClose'] as bool?) ?? true,
      showTrayTrackTooltip: (json['showTrayTrackTooltip'] as bool?) ?? true,
    );
  }
}

class BackgroundModeNotifier extends Notifier<BackgroundModeSettings> {
  static const MethodChannel _channel = MethodChannel('opendeck/background_tray');
  static const _fileName = 'opendeck_background.json';

  bool _hydrated = false;
  void Function(String action)? _trayActionCallback;

  @override
  BackgroundModeSettings build() {
    if (!_hydrated) {
      _hydrated = true;
      _installChannelHandler();
      unawaited(_hydrate());
    }
    return const BackgroundModeSettings();
  }

  void bindTrayActionHandler(void Function(String action) handler) {
    _trayActionCallback = handler;
  }

  void _installChannelHandler() {
    try {
      _channel.setMethodCallHandler((call) async {
        if (call.method == 'onTrayAction') {
          final action = call.arguments as String?;
          if (action != null) {
            _trayActionCallback?.call(action);
          }
        }
      });
    } catch (_) {}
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
      if (file != null && file.existsSync()) {
        final decoded = jsonDecode(await file.readAsString());
        if (decoded is Map<String, dynamic> && ref.mounted) {
          state = BackgroundModeSettings.fromJson(decoded);
        }
      }
    } catch (_) {}
    if (!ref.mounted) return;
    await _syncNative(state);
  }

  Future<void> _syncNative(BackgroundModeSettings s) async {
    if (!Platform.isWindows) return;
    try {
      await _channel.invokeMethod<void>(
        'setBackgroundEnabled',
        s.keepRunningInBackground && s.minimizeToTrayOnClose,
      );
    } catch (_) {}
  }

  Future<void> _save(BackgroundModeSettings next) async {
    try {
      final file = await _resolveFile();
      if (file != null) {
        await file.writeAsString(jsonEncode(next.toJson()));
      }
    } catch (_) {}
  }

  void _update(BackgroundModeSettings next) {
    state = next;
    unawaited(_save(next));
    unawaited(_syncNative(next));
  }

  void setKeepRunningInBackground(bool enabled) =>
      _update(state.copyWith(keepRunningInBackground: enabled));

  void setMinimizeToTrayOnClose(bool enabled) =>
      _update(state.copyWith(minimizeToTrayOnClose: enabled));

  void setShowTrayTrackTooltip(bool enabled) {
    _update(state.copyWith(showTrayTrackTooltip: enabled));
    if (!enabled &&
        Platform.isWindows &&
        state.keepRunningInBackground &&
        state.minimizeToTrayOnClose) {
      unawaited(
        _channel
            .invokeMethod<void>('updateTooltip', 'OpenDeck Music')
            .catchError((_) {}),
      );
    }
  }

  Future<bool> hideToTray() async {
    if (!Platform.isWindows) return false;
    try {
      final ok = await _channel.invokeMethod<bool>('hideToTray');
      return ok ?? true;
    } catch (_) {
      return false;
    }
  }

  Future<void> updateTrayTooltip(String text) async {
    if (!Platform.isWindows ||
        !state.showTrayTrackTooltip ||
        !state.keepRunningInBackground ||
        !state.minimizeToTrayOnClose) {
      return;
    }
    try {
      await _channel.invokeMethod<void>('updateTooltip', text);
    } catch (_) {}
  }

  Future<Map<String, Object?>> getTrayStatus() async {
    if (!Platform.isWindows) return const <String, Object?>{};
    try {
      final res = await _channel.invokeMethod<Map<Object?, Object?>>(
        'getTrayStatus',
      );
      if (res == null) return const <String, Object?>{};
      return <String, Object?>{
        for (final e in res.entries) e.key.toString(): e.value,
      };
    } catch (_) {
      return const <String, Object?>{};
    }
  }

  Future<void> updateTrayMiniPlayer({
    required String title,
    required String artist,
    required bool isPlaying,
    required double progress,
    bool isMuted = false,
    String source = '',
    int positionMs = 0,
    int durationMs = 0,
  }) async {
    if (!Platform.isWindows) return;
    try {
      await _channel.invokeMethod<void>('updateNowPlaying', <String, Object>{
        'title': title,
        'artist': artist,
        'source': source,
        'isPlaying': isPlaying,
        'isMuted': isMuted,
        'progress': progress.clamp(0.0, 1.0),
        'positionMs': positionMs,
        'durationMs': durationMs,
      });
    } catch (_) {}
  }

  Future<void> setGlobalHotkeysEnabled(bool enabled) async {
    if (!Platform.isWindows) return;
    try {
      await _channel.invokeMethod<void>('setGlobalHotkeysEnabled', enabled);
    } catch (_) {}
  }

  Future<void> quitCompletely() async {
    if (!Platform.isWindows) return;
    try {
      await _channel.invokeMethod<void>('quitApp');
    } catch (_) {}
  }
}

final backgroundModeProvider =
    NotifierProvider<BackgroundModeNotifier, BackgroundModeSettings>(
      BackgroundModeNotifier.new,
    );
