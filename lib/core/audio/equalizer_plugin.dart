import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:opendeck_kernel/kernel.dart';
import 'package:opendeck_plugin_player_audio_service/player_audio_service.dart';
import 'package:path_provider/path_provider.dart';

import '../di/kernel_provider.dart';

@immutable
class EqPreset {
  const EqPreset({
    required this.id,
    required this.label,
    required this.gains,
    this.preampDb = 0.0,
  });

  final String id;
  final String label;
  final List<double> gains;
  final double preampDb;

  static const List<int> bandFrequencies = <int>[
    31,
    62,
    125,
    250,
    500,
    1000,
    2000,
    4000,
    8000,
    16000,
  ];

  static const List<EqPreset> presets = <EqPreset>[
    EqPreset(
      id: 'flat',
      label: 'Плоский',
      gains: <double>[0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
    ),
    EqPreset(
      id: 'bass_boost',
      label: 'Бас буст',
      gains: <double>[6, 5, 4, 2, 0, 0, 0, 1, 2, 2],
      preampDb: -2.0,
    ),
    EqPreset(
      id: 'vocal',
      label: 'Вокал',
      gains: <double>[-2, -1, 0, 2, 4, 4, 3, 1, 0, -1],
    ),
    EqPreset(
      id: 'rock',
      label: 'Рок',
      gains: <double>[4, 3, 1, -1, -1, 1, 3, 4, 4, 3],
      preampDb: -1.5,
    ),
    EqPreset(
      id: 'electronic',
      label: 'Электроника',
      gains: <double>[5, 4, 2, 0, -1, 1, 2, 4, 5, 5],
      preampDb: -2.0,
    ),
    EqPreset(
      id: 'jazz',
      label: 'Джаз',
      gains: <double>[2, 1, 0, 1, 2, 1, 0, 1, 2, 3],
    ),
    EqPreset(
      id: 'night',
      label: 'Ночь',
      gains: <double>[-3, -2, 0, 1, 2, 2, 1, -1, -2, -3],
      preampDb: -1.0,
    ),
  ];
}

@immutable
class EqualizerState {
  const EqualizerState({
    this.enabled = false,
    this.presetId = 'flat',
    this.bandGainsDb = const <double>[0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
    this.preampDb = 0.0,
    this.normalizeLoudness = false,
    this.crossfadeSeconds = 0,
  });

  final bool enabled;
  final String presetId;
  final List<double> bandGainsDb;
  final double preampDb;
  final bool normalizeLoudness;
  /// Gentle track-switch volume crossfade (`0` = disabled, `1..10` seconds).
  final int crossfadeSeconds;

  /// Builds a valid `libmpv` `af` filter chain string (empty when bypassed).
  String toMpvFilterChain() {
    final filters = <String>[];
    if (enabled) {
      if (preampDb.abs() >= 0.1) {
        filters.add('volume=volume=${preampDb.toStringAsFixed(1)}dB');
      }
      for (var i = 0; i < EqPreset.bandFrequencies.length; i++) {
        final gain = i < bandGainsDb.length ? bandGainsDb[i] : 0.0;
        if (gain.abs() >= 0.1) {
          final freq = EqPreset.bandFrequencies[i];
          filters.add(
            'equalizer=f=$freq:width_type=o:w=1.0:g=${gain.toStringAsFixed(1)}',
          );
        }
      }
    }
    if (normalizeLoudness) {
      filters.add('dynaudnorm=f=150:g=15:p=0.92');
    }
    if (filters.isEmpty) return '';
    return 'lavfi=[${filters.join(',')}]';
  }

  EqualizerState copyWith({
    bool? enabled,
    String? presetId,
    List<double>? bandGainsDb,
    double? preampDb,
    bool? normalizeLoudness,
    int? crossfadeSeconds,
  }) {
    return EqualizerState(
      enabled: enabled ?? this.enabled,
      presetId: presetId ?? this.presetId,
      bandGainsDb: bandGainsDb ?? this.bandGainsDb,
      preampDb: preampDb ?? this.preampDb,
      normalizeLoudness: normalizeLoudness ?? this.normalizeLoudness,
      crossfadeSeconds: crossfadeSeconds ?? this.crossfadeSeconds,
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'enabled': enabled,
    'presetId': presetId,
    'bandGainsDb': bandGainsDb,
    'preampDb': preampDb,
    'normalizeLoudness': normalizeLoudness,
    'crossfadeSeconds': crossfadeSeconds,
  };

  static EqualizerState fromJson(Map<String, dynamic> json) {
    final rawGains = json['bandGainsDb'];
    final parsedGains = List<double>.generate(EqPreset.bandFrequencies.length, (
      i,
    ) {
      if (rawGains is List && i < rawGains.length && rawGains[i] is num) {
        return (rawGains[i] as num).toDouble().clamp(-12.0, 12.0);
      }
      return 0.0;
    });
    return EqualizerState(
      enabled: (json['enabled'] as bool?) ?? false,
      presetId: (json['presetId'] as String?) ?? 'flat',
      bandGainsDb: List<double>.unmodifiable(parsedGains),
      preampDb: ((json['preampDb'] as num?)?.toDouble() ?? 0.0).clamp(
        -12.0,
        12.0,
      ),
      normalizeLoudness: (json['normalizeLoudness'] as bool?) ?? false,
      crossfadeSeconds: ((json['crossfadeSeconds'] as int?) ?? 0).clamp(0, 10),
    );
  }
}

/// 10-band parametric EQ & loudness normalizer (`dsp:equalizer`).
/// Applies live `af` filter chains to desktop `libmpv` playback engine.
class EqualizerService {
  EqualizerService({this.storageFileProvider, this.playerResolver})
    : state = ValueNotifier<EqualizerState>(const EqualizerState());

  static const serviceName = 'dsp:equalizer';
  static const _fileName = 'opendeck_equalizer.json';

  final Future<File?> Function()? storageFileProvider;
  final PlayerService? Function()? playerResolver;
  final ValueNotifier<EqualizerState> state;
  bool _disposed = false;
  Future<void> _persistChain = Future<void>.value();

  bool get isDisposed => _disposed;

  Future<File?> _resolveFile() async {
    if (storageFileProvider != null) return storageFileProvider!();
    try {
      final dir = await getApplicationSupportDirectory();
      return File('${dir.path}${Platform.pathSeparator}$_fileName');
    } catch (_) {
      return null;
    }
  }

  Future<void> load() async {
    final file = await _resolveFile();
    if (file == null || !file.existsSync() || _disposed) return;
    try {
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is Map<String, dynamic> && !_disposed) {
        state.value = EqualizerState.fromJson(decoded);
        await applyToPlayer();
      }
    } catch (_) {}
  }

  Future<void> update(EqualizerState next) async {
    if (_disposed) return;
    final prev = state.value;
    state.value = next;
    final audioChanged =
        prev.enabled != next.enabled ||
        prev.preampDb != next.preampDb ||
        prev.normalizeLoudness != next.normalizeLoudness ||
        !listEquals(prev.bandGainsDb, next.bandGainsDb);
    if (audioChanged) {
      await applyToPlayer();
    }
    final encoded = jsonEncode(next.toJson());
    _persistChain = _persistChain.then((_) async {
      if (_disposed) return;
      final file = await _resolveFile();
      if (file == null) return;
      try {
        await file.parent.create(recursive: true);
        await file.writeAsString(encoded, flush: true);
      } catch (_) {}
    });
    await _persistChain;
  }

  Future<void> applyToPlayer() async {
    if (_disposed) return;
    final player = playerResolver?.call();
    if (player == null) return;
    final s = state.value;
    await player.setAudioFilterChain(s.toMpvFilterChain());
    await player.setEqualizer(
      enabled: s.enabled,
      gainsDb: s.bandGainsDb,
      preampDb: s.preampDb,
      normalizeLoudness: s.normalizeLoudness,
    );
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    final player = playerResolver?.call();
    if (player != null) {
      try {
        await player.setAudioFilterChain('');
        await player.setEqualizer(
          enabled: false,
          gainsDb: const <double>[],
          preampDb: 0.0,
          normalizeLoudness: false,
        );
      } catch (_) {}
    }
    state.dispose();
  }
}

class EqualizerPlugin implements Plugin {
  EqualizerPlugin({this.loadOnStart = false});

  static const pluginId = 'dsp:equalizer';
  static const serviceName = EqualizerService.serviceName;

  final bool loadOnStart;

  @override
  String get id => pluginId;

  @override
  String get version => '1.0.0';

  @override
  Future<void> apply(AppContext ctx) async {
    final service = EqualizerService(
      playerResolver: () => ctx.tryGet<PlayerService>(PlayerService.serviceName),
    );
    ctx.effect(() {
      ctx.onDisposeAsync(service.dispose);
      ctx.provide<EqualizerService>(serviceName, service);
      if (loadOnStart) {
        unawaited(service.load());
      }
    });
  }

  @override
  Future<void> dispose() async {}
}

class EqualizerController extends Notifier<EqualizerState> {
  EqualizerService? _boundService;
  ValueListenable<EqualizerState>? _bound;
  VoidCallback? _listener;

  @override
  EqualizerState build() {
    ref.onDispose(_unbind);
    final service = ref
        .watch(kernelProvider)
        .value
        ?.context
        .tryGet<EqualizerService>(EqualizerService.serviceName);
    _unbind();
    if (service == null || service.isDisposed) return const EqualizerState();
    _boundService = service;
    _bound = service.state;
    _listener = () {
      if (ref.mounted && !service.isDisposed) state = service.state.value;
    };
    _bound!.addListener(_listener!);
    return service.state.value;
  }

  void _unbind() {
    try {
      if (_bound != null &&
          _listener != null &&
          _boundService?.isDisposed != true) {
        _bound!.removeListener(_listener!);
      }
    } catch (_) {
    } finally {
      _boundService = null;
      _bound = null;
      _listener = null;
    }
  }

  EqualizerService? _service() => ref
      .read(kernelProvider)
      .value
      ?.context
      .tryGet<EqualizerService>(EqualizerService.serviceName);

  Future<void> setEnabled(bool enabled) async =>
      _service()?.update(state.copyWith(enabled: enabled));

  Future<void> setNormalizeLoudness(bool enabled) async =>
      _service()?.update(state.copyWith(normalizeLoudness: enabled));

  Future<void> setPreamp(double db) async =>
      _service()?.update(state.copyWith(preampDb: db.clamp(-12.0, 12.0)));

  Future<void> setCrossfadeSeconds(int seconds) async =>
      _service()?.update(state.copyWith(crossfadeSeconds: seconds.clamp(0, 10)));

  Future<void> setBandGain(int index, double db) async {
    final next = List<double>.from(state.bandGainsDb);
    if (index < 0 || index >= next.length) return;
    next[index] = db.clamp(-12.0, 12.0);
    await _service()?.update(
      state.copyWith(
        enabled: true,
        presetId: 'custom',
        bandGainsDb: List<double>.unmodifiable(next),
      ),
    );
  }

  Future<void> applyPreset(EqPreset preset) async => _service()?.update(
    state.copyWith(
      enabled: preset.id != 'flat' || state.enabled,
      presetId: preset.id,
      bandGainsDb: List<double>.unmodifiable(preset.gains),
      preampDb: preset.preampDb,
    ),
  );

  Future<void> restoreFromJson(Map<String, dynamic> json) async =>
      _service()?.update(EqualizerState.fromJson(json));
}

final equalizerControllerProvider =
    NotifierProvider<EqualizerController, EqualizerState>(
      EqualizerController.new,
    );
