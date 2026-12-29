import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:opendeck_kernel/kernel.dart';
import 'package:opendeck_music_source_api/music_source_api.dart';
import 'package:path_provider/path_provider.dart';

import '../di/kernel_provider.dart';

@immutable
class ListeningHistoryEntry {
  const ListeningHistoryEntry({
    required this.trackKey,
    required this.title,
    required this.artist,
    required this.source,
    required this.playedAt,
    this.bpm,
  });

  final String trackKey;
  final String title;
  final String artist;
  final String source;
  final DateTime playedAt;
  final double? bpm;

  Map<String, Object?> toJson() => <String, Object?>{
    'trackKey': trackKey,
    'title': title,
    'artist': artist,
    'source': source,
    'playedAt': playedAt.toUtc().toIso8601String(),
    if (bpm != null) 'bpm': bpm,
  };

  static ListeningHistoryEntry? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final key = raw['trackKey']?.toString();
    final title = raw['title']?.toString();
    if (key == null || key.isEmpty || title == null) return null;
    return ListeningHistoryEntry(
      trackKey: key,
      title: title,
      artist: raw['artist']?.toString() ?? '',
      source: raw['source']?.toString() ?? 'unknown',
      playedAt:
          DateTime.tryParse(raw['playedAt']?.toString() ?? '')?.toLocal() ??
          DateTime.now(),
      bpm: (raw['bpm'] as num?)?.toDouble(),
    );
  }
}

@immutable
class ListeningStatsState {
  const ListeningStatsState({
    this.totalPlays = 0,
    this.totalSeconds = 0,
    this.recent = const <ListeningHistoryEntry>[],
    this.artistCounts = const <String, int>{},
    this.sourceCounts = const <String, int>{},
  });

  final int totalPlays;
  final int totalSeconds;
  final List<ListeningHistoryEntry> recent;
  final Map<String, int> artistCounts;
  final Map<String, int> sourceCounts;

  List<MapEntry<String, int>> get topArtists {
    final entries = artistCounts.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return entries.take(5).toList();
  }

  List<MapEntry<String, int>> get topSources {
    final entries = sourceCounts.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return entries;
  }

  Set<String> get recentTrackKeys => recent.map((e) => e.trackKey).toSet();

  Map<String, Object?> toJson() => <String, Object?>{
    'totalPlays': totalPlays,
    'totalSeconds': totalSeconds,
    'recent': recent.map((e) => e.toJson()).toList(),
    'artistCounts': artistCounts,
    'sourceCounts': sourceCounts,
  };

  static ListeningStatsState fromJson(Map<String, dynamic> json) {
    final rawRecent = json['recent'];
    final recent = rawRecent is List
        ? rawRecent
              .map(ListeningHistoryEntry.fromJson)
              .whereType<ListeningHistoryEntry>()
              .toList()
        : const <ListeningHistoryEntry>[];
    Map<String, int> parseMap(Object? raw) {
      if (raw is! Map) return const <String, int>{};
      final out = <String, int>{};
      for (final e in raw.entries) {
        final v = e.value;
        if (v is int && v > 0) out[e.key.toString()] = v;
      }
      return out;
    }

    return ListeningStatsState(
      totalPlays: (json['totalPlays'] as int?) ?? 0,
      totalSeconds: (json['totalSeconds'] as int?) ?? 0,
      recent: List<ListeningHistoryEntry>.unmodifiable(recent),
      artistCounts: Map<String, int>.unmodifiable(
        parseMap(json['artistCounts']),
      ),
      sourceCounts: Map<String, int>.unmodifiable(
        parseMap(json['sourceCounts']),
      ),
    );
  }
}

/// 100% local, zero-telemetry listening statistics module (`system:stats`).
class ListeningStatsService {
  ListeningStatsService({this.storageFileProvider})
    : state = ValueNotifier<ListeningStatsState>(const ListeningStatsState());

  static const serviceName = 'system:stats';
  static const _fileName = 'opendeck_listening_stats.json';
  static const _maxRecent = 100;

  final Future<File?> Function()? storageFileProvider;
  final ValueNotifier<ListeningStatsState> state;

  String? _lastRecordedTrackKey;
  DateTime? _lastRecordedAt;
  bool _disposed = false;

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
        state.value = ListeningStatsState.fromJson(decoded);
      }
    } catch (_) {}
  }

  Future<void> recordPlay(
    Track track, {
    int listenedSeconds = 0,
    bool force = false,
  }) async {
    if (_disposed) return;
    final now = DateTime.now();
    if (!force &&
        _lastRecordedTrackKey == track.key &&
        _lastRecordedAt != null &&
        now.difference(_lastRecordedAt!).inSeconds < 60) {
      return;
    }
    _lastRecordedTrackKey = track.key;
    _lastRecordedAt = now;

    final prev = state.value;
    final artists = Map<String, int>.from(prev.artistCounts);
    if (track.artist.trim().isNotEmpty) {
      final artist = track.artist.trim();
      artists[artist] = (artists[artist] ?? 0) + 1;
    }
    final sources = Map<String, int>.from(prev.sourceCounts);
    sources[track.source] = (sources[track.source] ?? 0) + 1;

    final recent = <ListeningHistoryEntry>[
      ListeningHistoryEntry(
        trackKey: track.key,
        title: track.title,
        artist: track.artist,
        source: track.source,
        playedAt: now,
        bpm: track.bpm,
      ),
      ...prev.recent.where((e) => e.trackKey != track.key),
    ];
    if (recent.length > _maxRecent) {
      recent.removeRange(_maxRecent, recent.length);
    }

    final next = ListeningStatsState(
      totalPlays: prev.totalPlays + 1,
      totalSeconds: prev.totalSeconds + listenedSeconds.clamp(0, 7200),
      recent: List<ListeningHistoryEntry>.unmodifiable(recent),
      artistCounts: Map<String, int>.unmodifiable(artists),
      sourceCounts: Map<String, int>.unmodifiable(sources),
    );
    state.value = next;
    await _persist(next);
  }

  Future<void> clear() async {
    if (_disposed) return;
    const empty = ListeningStatsState();
    state.value = empty;
    _lastRecordedTrackKey = null;
    _lastRecordedAt = null;
    await _persist(empty);
  }

  Future<void> _persist(ListeningStatsState snapshot) async {
    final file = await _resolveFile();
    if (file == null) return;
    try {
      await file.writeAsString(jsonEncode(snapshot.toJson()), flush: true);
    } catch (_) {}
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    state.dispose();
  }
}

class ListeningStatsPlugin implements Plugin {
  ListeningStatsPlugin({this.storageFileProvider, this.loadOnStart = false});

  static const pluginId = 'system:stats';
  static const serviceName = ListeningStatsService.serviceName;

  final Future<File?> Function()? storageFileProvider;
  final bool loadOnStart;

  @override
  String get id => pluginId;

  @override
  String get version => '1.0.0';

  @override
  Future<void> apply(AppContext ctx) async {
    final service = ListeningStatsService(
      storageFileProvider: storageFileProvider,
    );
    ctx.effect(() {
      ctx.onDisposeAsync(service.dispose);
      ctx.provide<ListeningStatsService>(serviceName, service);
      if (loadOnStart) {
        unawaited(service.load());
      }
    });
  }

  @override
  Future<void> dispose() async {}
}

final listeningStatsStorageProvider = Provider<Future<File?> Function()?>(
  (ref) => null,
);

class ListeningStatsController extends Notifier<ListeningStatsState> {
  ValueListenable<ListeningStatsState>? _bound;
  VoidCallback? _listener;

  @override
  ListeningStatsState build() {
    ref.onDispose(_unbind);
    final service = ref
        .watch(kernelProvider)
        .value
        ?.context
        .tryGet<ListeningStatsService>(ListeningStatsService.serviceName);
    _unbind();
    if (service == null) return const ListeningStatsState();
    _bound = service.state;
    _listener = () {
      if (ref.mounted) state = service.state.value;
    };
    _bound!.addListener(_listener!);
    return service.state.value;
  }

  void _unbind() {
    if (_bound != null && _listener != null) {
      _bound!.removeListener(_listener!);
    }
    _bound = null;
    _listener = null;
  }

  Future<void> clear() async {
    final service = ref
        .read(kernelProvider)
        .value
        ?.context
        .tryGet<ListeningStatsService>(ListeningStatsService.serviceName);
    await service?.clear();
  }
}

final listeningStatsControllerProvider =
    NotifierProvider<ListeningStatsController, ListeningStatsState>(
      ListeningStatsController.new,
    );
