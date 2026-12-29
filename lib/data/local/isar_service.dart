import 'dart:io';

import 'package:isar_community/isar.dart';
import 'package:path_provider/path_provider.dart';

import 'isar_models/cached_track.dart';
import 'isar_models/like_record.dart';
import 'isar_models/playlist_record.dart';

/// Single-isolate Isar database coordinator (`isar_community`).
///
/// Respects Section 13: Isar instances are not thread-safe across isolates, so
/// all collection mutations go through this managed instance on the main isolate.
class IsarService {
  IsarService._(this._isar);

  final Isar _isar;

  Isar get instance => _isar;
  bool get isOpen => _isar.isOpen;

  /// Opens (or reuses) the local Isar database.
  static Future<IsarService> open({
    String? directory,
    String name = 'opendeck_music',
  }) async {
    final existing = Isar.getInstance(name);
    if (existing != null && existing.isOpen) {
      return IsarService._(existing);
    }

    final resolvedDir =
        directory ?? (await getApplicationSupportDirectory()).path;
    await Directory(resolvedDir).create(recursive: true);

    final isar = await Isar.open(
      [CachedTrackSchema, PlaylistRecordSchema, LikeRecordSchema],
      directory: resolvedDir,
      name: name,
    );
    return IsarService._(isar);
  }

  /// Opens (or reuses) Isar synchronously (fast main-isolate open and
  /// FakeAsync-safe for Flutter widget tests).
  static IsarService openSync({
    required String directory,
    String name = 'opendeck_music',
  }) {
    final existing = Isar.getInstance(name);
    if (existing != null && existing.isOpen) {
      return IsarService._(existing);
    }
    Directory(directory).createSync(recursive: true);
    final isar = Isar.openSync(
      [CachedTrackSchema, PlaylistRecordSchema, LikeRecordSchema],
      directory: directory,
      name: name,
    );
    return IsarService._(isar);
  }

  Future<void> close({bool deleteFromDisk = false}) async {
    if (_isar.isOpen) {
      await _isar.close(deleteFromDisk: deleteFromDisk);
    }
  }

  // ---- Cached Tracks ----

  Future<void> upsertTrack(CachedTrack track) async {
    await _isar.writeTxn(() async {
      await _isar.cachedTracks.putByTrackKey(track);
    });
  }

  void upsertTrackSync(CachedTrack track) {
    _isar.writeTxnSync(() {
      _isar.cachedTracks.putByTrackKeySync(track);
    });
  }

  Future<void> upsertTracks(List<CachedTrack> tracks) async {
    if (tracks.isEmpty) return;
    await _isar.writeTxn(() async {
      await _isar.cachedTracks.putAllByTrackKey(tracks);
    });
  }

  void upsertTracksSync(List<CachedTrack> tracks) {
    if (tracks.isEmpty) return;
    _isar.writeTxnSync(() {
      _isar.cachedTracks.putAllByTrackKeySync(tracks);
    });
  }

  Future<CachedTrack?> getTrack(String source, String sourceId) {
    return _isar.cachedTracks.getByTrackKey('$source:$sourceId');
  }

  Future<List<CachedTrack>> getAllTracks() {
    return _isar.cachedTracks.where().findAll();
  }

  List<CachedTrack> getAllTracksSync() {
    return _isar.cachedTracks.where().findAllSync();
  }

  /// Fast indexed BPM range query for the Library BPM slider filter.
  Future<List<CachedTrack>> filterByBpm(double minBpm, double maxBpm) {
    return _isar.cachedTracks
        .filter()
        .bpmBetween(minBpm, maxBpm, includeLower: true, includeUpper: true)
        .findAll();
  }

  List<CachedTrack> filterByBpmSync(double minBpm, double maxBpm) {
    return _isar.cachedTracks
        .filter()
        .bpmBetween(minBpm, maxBpm, includeLower: true, includeUpper: true)
        .findAllSync();
  }

  Future<List<CachedTrack>> searchTracks(String query) {
    final q = query.trim();
    if (q.isEmpty) return getAllTracks();
    return _isar.cachedTracks
        .filter()
        .titleContains(q, caseSensitive: false)
        .or()
        .artistContains(q, caseSensitive: false)
        .or()
        .albumContains(q, caseSensitive: false)
        .findAll();
  }

  List<CachedTrack> searchTracksSync(String query) {
    final q = query.trim();
    if (q.isEmpty) return getAllTracksSync();
    return _isar.cachedTracks
        .filter()
        .titleContains(q, caseSensitive: false)
        .or()
        .artistContains(q, caseSensitive: false)
        .or()
        .albumContains(q, caseSensitive: false)
        .findAllSync();
  }

  Stream<List<CachedTrack>> watchAllTracks() {
    return _isar.cachedTracks.where().watch(fireImmediately: true);
  }

  Stream<void> watchTracksLazy() {
    return _isar.cachedTracks.watchLazy(fireImmediately: false);
  }

  // ---- Likes ----

  Future<void> upsertLike({
    required String source,
    required String sourceId,
    required bool liked,
    DateTime? updatedAt,
  }) async {
    final record = LikeRecord()
      ..likeKey = '$source:$sourceId'
      ..sourceId = sourceId
      ..source = source
      ..liked = liked
      ..updatedAt = (updatedAt ?? DateTime.now()).toUtc();
    await _isar.writeTxn(() async {
      await _isar.likeRecords.putByLikeKey(record);
    });
  }

  Future<bool> isTrackLiked(String source, String sourceId) async {
    final rec = await _isar.likeRecords.getByLikeKey('$source:$sourceId');
    return rec?.liked ?? false;
  }

  Future<List<LikeRecord>> getLikes({bool onlyLiked = false}) {
    if (onlyLiked) {
      return _isar.likeRecords.filter().likedEqualTo(true).findAll();
    }
    return _isar.likeRecords.where().findAll();
  }

  List<LikeRecord> getLikesSync({bool onlyLiked = false}) {
    if (onlyLiked) {
      return _isar.likeRecords.filter().likedEqualTo(true).findAllSync();
    }
    return _isar.likeRecords.where().findAllSync();
  }

  // ---- Playlists ----

  Future<void> upsertPlaylist(PlaylistRecord record) async {
    await _isar.writeTxn(() async {
      await _isar.playlistRecords.putByPlaylistKey(record);
    });
  }

  void upsertPlaylistSync(PlaylistRecord record) {
    _isar.writeTxnSync(() {
      _isar.playlistRecords.putByPlaylistKeySync(record);
    });
  }

  Future<List<PlaylistRecord>> getPlaylists() {
    return _isar.playlistRecords.where().findAll();
  }

  List<PlaylistRecord> getPlaylistsSync() {
    return _isar.playlistRecords.where().findAllSync();
  }

  PlaylistRecord? getPlaylistByKeySync(String playlistKey) {
    return _isar.playlistRecords.getByPlaylistKeySync(playlistKey);
  }

  Future<void> deletePlaylist(String playlistKey) async {
    await _isar.writeTxn(() async {
      await _isar.playlistRecords.deleteByPlaylistKey(playlistKey);
    });
  }

  void deletePlaylistSync(String playlistKey) {
    _isar.writeTxnSync(() {
      _isar.playlistRecords.deleteByPlaylistKeySync(playlistKey);
    });
  }

  List<CachedTrack> getTracksByKeysSync(List<String> trackKeys) {
    final result = <CachedTrack>[];
    for (final key in trackKeys) {
      final rec = _isar.cachedTracks.getByTrackKeySync(key);
      if (rec != null) result.add(rec);
    }
    return result;
  }

  // ---- Cross-platform JSON Export / Import (never raw Isar binaries!) ----

  Future<List<Map<String, dynamic>>> exportTracksJson() async {
    final items = await getAllTracks();
    return items.map((e) => e.toJson()).toList();
  }

  Future<List<Map<String, dynamic>>> exportPlaylistsJson() async {
    final items = await getPlaylists();
    return items.map((e) => e.toJson()).toList();
  }

  Future<List<Map<String, dynamic>>> exportLikesJson() async {
    final items = await getLikes();
    return items.map((e) => e.toJson()).toList();
  }

  /// Also exposes Isar's native `collection.exportJson()` for full diagnostics.
  Future<Map<String, List<Map<String, dynamic>>>> exportRawIsarJson() async {
    return <String, List<Map<String, dynamic>>>{
      'tracks': await _isar.cachedTracks.where().exportJson(),
      'playlists': await _isar.playlistRecords.where().exportJson(),
      'likes': await _isar.likeRecords.where().exportJson(),
    };
  }

  /// Merges tracks, playlists, and likes by composite `(source, sourceId)` keys
  /// without duplicating existing rows. When [newCacheDir] is provided, rewrites
  /// `localPath` basenames to the current device's cache directory (only when
  /// the restored file actually exists on disk) and preserves existing valid
  /// metadata on conflict.
  Future<void> importJsonBundle({
    List<Map<String, dynamic>> tracks = const [],
    List<Map<String, dynamic>> playlists = const [],
    List<Map<String, dynamic>> likes = const [],
    String? newCacheDir,
    bool requireExistingLocalFile = false,
  }) async {
    final sep = Platform.pathSeparator;
    final parsedTracks = <CachedTrack>[];
    for (final raw in tracks) {
      try {
        final item = CachedTrack.fromJson(raw);
        if (newCacheDir != null &&
            item.localPath != null &&
            item.localPath!.isNotEmpty) {
          final normalized = item.localPath!.replaceAll('\\', '/');
          final fileName = normalized.split('/').last.trim();
          final validName =
              fileName.isNotEmpty &&
              fileName != '.' &&
              fileName != '..' &&
              !fileName.contains('..') &&
              !fileName.contains(':');
          if (validName) {
            final candidate = '$newCacheDir$sep$fileName';
            item.localPath =
                (!requireExistingLocalFile || File(candidate).existsSync())
                ? candidate
                : null;
          } else {
            item.localPath = null;
          }
        }
        final existing = _isar.cachedTracks.getByTrackKeySync(item.trackKey);
        if (existing != null) {
          if ((item.localPath == null || item.localPath!.isEmpty) &&
              existing.localPath != null &&
              File(existing.localPath!).existsSync()) {
            item.localPath = existing.localPath;
          }
          item.bpm ??= existing.bpm;
          item.streamUrl ??= existing.streamUrl;
          if (item.tags.isEmpty && existing.tags.isNotEmpty) {
            item.tags = existing.tags;
          }
        }
        parsedTracks.add(item);
      } catch (_) {
        // Skip malformed individual track entries without failing full import.
      }
    }

    final parsedPlaylists = <PlaylistRecord>[];
    for (final raw in playlists) {
      try {
        parsedPlaylists.add(PlaylistRecord.fromJson(raw));
      } catch (_) {}
    }

    final parsedLikes = <LikeRecord>[];
    for (final raw in likes) {
      try {
        parsedLikes.add(LikeRecord.fromJson(raw));
      } catch (_) {}
    }

    await _isar.writeTxn(() async {
      if (parsedTracks.isNotEmpty) {
        await _isar.cachedTracks.putAllByTrackKey(parsedTracks);
      }
      if (parsedPlaylists.isNotEmpty) {
        await _isar.playlistRecords.putAllByPlaylistKey(parsedPlaylists);
      }
      if (parsedLikes.isNotEmpty) {
        await _isar.likeRecords.putAllByLikeKey(parsedLikes);
      }
    });
  }
}
