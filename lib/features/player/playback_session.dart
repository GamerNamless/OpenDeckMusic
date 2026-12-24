import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:opendeck_music_source_api/music_source_api.dart';

enum PlaybackRepeatMode { off, all, one }

/// Lightweight snapshot of the listening session that survives app restarts.
///
/// Only track metadata and playback preferences are stored. Ephemeral
/// [Track.playbackSource] values (signed URLs and auth headers) are
/// intentionally not serialized: a source is asked for a fresh stream when
/// playback is resumed.
@immutable
class PlaybackSession {
  const PlaybackSession({
    required this.queue,
    required this.currentIndex,
    this.volume = 1.0,
    this.isMuted = false,
    this.speed = 1.0,
    this.isShuffleEnabled = false,
    this.repeatMode = PlaybackRepeatMode.off,
  });

  static const int formatVersion = 1;
  static const int maxStoredTracks = 2000;

  final List<Track> queue;
  final int currentIndex;
  final double volume;
  final bool isMuted;
  final double speed;
  final bool isShuffleEnabled;
  final PlaybackRepeatMode repeatMode;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'version': formatVersion,
    'queue': <Map<String, dynamic>>[for (final track in queue) track.toJson()],
    'currentIndex': currentIndex,
    'volume': volume,
    'isMuted': isMuted,
    'speed': speed,
    'shuffleEnabled': isShuffleEnabled,
    'repeatMode': repeatMode.name,
  };

  /// Parses untrusted JSON into a safe, normalized session.
  ///
  /// Malformed tracks are skipped individually; a completely invalid file
  /// returns `null` instead of breaking app startup.
  static PlaybackSession? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final rawQueue = raw['queue'];
    if (rawQueue is! List || rawQueue.isEmpty) return null;

    final queue = <Track>[];
    final seenKeys = <String>{};
    for (final item in rawQueue.take(maxStoredTracks)) {
      if (item is! Map) continue;
      try {
        final track = Track.fromJson(Map<String, dynamic>.from(item));
        if (track.sourceId.isEmpty ||
            track.source.isEmpty ||
            track.title.isEmpty) {
          continue;
        }
        if (seenKeys.add(track.key)) queue.add(track);
      } catch (_) {
        // Ignore one corrupt entry and keep the rest of the queue.
      }
    }
    if (queue.isEmpty) return null;

    final rawIndex = raw['currentIndex'];
    final parsedIndex = rawIndex is num ? rawIndex.toInt() : 0;
    final currentIndex = parsedIndex.clamp(0, queue.length - 1);

    final rawVolume = raw['volume'];
    final volume = rawVolume is num && rawVolume.isFinite
        ? rawVolume.toDouble().clamp(0.0, 1.0)
        : 1.0;
    final rawSpeed = raw['speed'];
    final speed = rawSpeed is num && rawSpeed.isFinite
        ? rawSpeed.toDouble().clamp(0.5, 2.0)
        : 1.0;
    final repeatMode = PlaybackRepeatMode.values.firstWhere(
      (mode) => mode.name == raw['repeatMode'],
      orElse: () => PlaybackRepeatMode.off,
    );

    return PlaybackSession(
      queue: List<Track>.unmodifiable(queue),
      currentIndex: currentIndex,
      volume: volume,
      isMuted: raw['isMuted'] == true || volume == 0.0,
      speed: speed,
      isShuffleEnabled: raw['shuffleEnabled'] == true,
      repeatMode: repeatMode,
    );
  }
}

/// Persistence boundary for [PlaybackSession]. The default implementation is
/// a no-op; the real file-backed store is wired in `main.dart`.
abstract interface class PlaybackSessionStore {
  Future<PlaybackSession?> load();

  Future<void> save(PlaybackSession session);

  /// Waits until all queued writes are on disk.
  Future<void> flush();
}

class NoopPlaybackSessionStore implements PlaybackSessionStore {
  const NoopPlaybackSessionStore();

  @override
  Future<PlaybackSession?> load() async => null;

  @override
  Future<void> save(PlaybackSession session) async {}

  @override
  Future<void> flush() async {}
}

/// In-memory store for tests and isolated previews.
class MemoryPlaybackSessionStore implements PlaybackSessionStore {
  PlaybackSession? session;

  @override
  Future<PlaybackSession?> load() async => session;

  @override
  Future<void> save(PlaybackSession value) async {
    session = value;
  }

  @override
  Future<void> flush() async {}
}

/// JSON file store with serialized, temp-file-and-rename writes.
class FilePlaybackSessionStore implements PlaybackSessionStore {
  FilePlaybackSessionStore(this.file);

  final File file;
  Future<void> _tail = Future<void>.value();

  @override
  Future<PlaybackSession?> load() async {
    try {
      if (!await file.exists()) return null;
      final raw = await file.readAsString();
      if (raw.trim().isEmpty) return null;
      return PlaybackSession.tryParse(jsonDecode(raw));
    } on FileSystemException {
      return null;
    } on FormatException {
      return null;
    }
  }

  @override
  Future<void> save(PlaybackSession session) {
    final encoded = jsonEncode(session.toJson());
    // Chain writes so an older, slower save can never overwrite a newer one.
    final write = _tail
        .catchError((Object _) {})
        .then((_) => _writeAtomically(encoded));
    _tail = write;
    return write;
  }

  @override
  Future<void> flush() => _tail;

  Future<void> _writeAtomically(String encoded) async {
    await file.parent.create(recursive: true);
    final temp = File('${file.path}.tmp');
    await temp.writeAsString(encoded, flush: true);
    try {
      await temp.rename(file.path);
    } on FileSystemException {
      // Windows may refuse to replace an existing destination via rename.
      if (await file.exists()) await file.delete();
      await temp.rename(file.path);
    }
  }
}

/// Overridable so tests never touch the user's real playback session.
final playbackSessionStoreProvider = Provider<PlaybackSessionStore>(
  (ref) => const NoopPlaybackSessionStore(),
);
