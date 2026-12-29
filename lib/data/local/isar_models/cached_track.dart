import 'package:isar_community/isar.dart';
import 'package:opendeck_music_source_api/music_source_api.dart';

import '../../../domain/audio/offline_cache_policy.dart';

part 'cached_track.g.dart';

@collection
class CachedTrack {
  Id id = Isar.autoIncrement;

  /// Composite unique key (`<source>:<sourceId>`) for idempotent merge on import/sync.
  @Index(unique: true, replace: true)
  late String trackKey;

  @Index()
  late String sourceId;

  @Index()
  late String source;

  late String title;
  late String artist;
  String? album;
  String? coverUrl;
  String? localPath;
  String? streamUrl;
  int? durationMs;

  @Index()
  double? bpm;

  List<String> tags = const <String>[];
  int? year;
  bool explicit = false;
  String? label;
  int? bitrateKbps;

  late DateTime cachedAt;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'trackKey': trackKey,
    'sourceId': sourceId,
    'source': source,
    'title': title,
    'artist': artist,
    'album': album,
    'coverUrl': coverUrl,
    'localPath': localPath,
    if (streamUrl != null) 'streamUrl': streamUrl,
    'durationMs': durationMs,
    'bpm': bpm,
    'tags': tags,
    if (year != null) 'year': year,
    if (explicit) 'explicit': explicit,
    if (label != null) 'label': label,
    if (bitrateKbps != null) 'bitrateKbps': bitrateKbps,
    'cachedAt': cachedAt.toUtc().toIso8601String(),
  };

  static CachedTrack fromJson(Map<String, dynamic> json) {
    final source = json['source'] as String;
    final sourceId = json['sourceId'] as String;
    return CachedTrack()
      ..trackKey = (json['trackKey'] as String?) ?? '$source:$sourceId'
      ..sourceId = sourceId
      ..source = source
      ..title = json['title'] as String
      ..artist = json['artist'] as String
      ..album = json['album'] as String?
      ..coverUrl = json['coverUrl'] as String?
      ..localPath = json['localPath'] as String?
      ..streamUrl = json['streamUrl'] as String?
      ..durationMs = (json['durationMs'] as num?)?.toInt()
      ..bpm = (json['bpm'] as num?)?.toDouble()
      ..tags = json['tags'] is List
          ? List<String>.from((json['tags'] as List).whereType<String>())
          : const <String>[]
      ..year = (json['year'] as num?)?.toInt()
      ..explicit = (json['explicit'] as bool?) ?? false
      ..label = json['label'] as String?
      ..bitrateKbps = (json['bitrateKbps'] as num?)?.toInt()
      ..cachedAt = json['cachedAt'] is String
          ? DateTime.parse(json['cachedAt'] as String)
          : json['cachedAt'] is int
          ? DateTime.fromMicrosecondsSinceEpoch(json['cachedAt'] as int)
          : DateTime.now().toUtc();
  }

  static CachedTrack fromEntity(Track track, {DateTime? cachedAt}) {
    final directUrl = switch (track.playbackSource) {
      DirectStreamSource(:final url) => url.toString(),
      _ => null,
    };
    return CachedTrack()
      ..trackKey = track.key
      ..sourceId = track.sourceId
      ..source = track.source
      ..title = track.title
      ..artist = track.artist
      ..album = track.album
      ..coverUrl = track.coverUrl
      ..localPath = track.localPath
      ..streamUrl = directUrl
      ..durationMs = track.durationMs
      ..bpm = track.bpm
      ..tags = List<String>.from(track.tags)
      ..year = track.year
      ..explicit = track.explicit
      ..label = track.label
      ..bitrateKbps = track.bitrateKbps
      ..cachedAt = (cachedAt ?? DateTime.now()).toUtc();
  }

  Track toEntity({bool isLiked = false, bool validateLocalPath = false}) {
    final effectiveLocalPath =
        validateLocalPath && !OfflineCachePolicy.isValidAudioFile(localPath)
        ? null
        : localPath;
    PlaybackSource? resolvedSource;
    if (effectiveLocalPath != null) {
      resolvedSource = LocalFileSource(effectiveLocalPath);
    } else if (streamUrl != null && streamUrl!.trim().isNotEmpty) {
      final parsedUri = Uri.tryParse(streamUrl!.trim());
      if (parsedUri != null &&
          (parsedUri.scheme == 'http' || parsedUri.scheme == 'https')) {
        resolvedSource = DirectStreamSource(parsedUri);
      }
    }
    return Track(
      sourceId: sourceId,
      source: source,
      title: title,
      artist: artist,
      album: album,
      coverUrl: coverUrl,
      durationMs: durationMs,
      localPath: effectiveLocalPath,
      bpm: bpm,
      isLiked: isLiked,
      tags: List<String>.unmodifiable(tags),
      year: year,
      explicit: explicit,
      label: label,
      bitrateKbps: bitrateKbps,
      playbackSource: resolvedSource,
    );
  }
}
