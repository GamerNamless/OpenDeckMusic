import 'package:isar_community/isar.dart';

part 'playlist_record.g.dart';

@collection
class PlaylistRecord {
  Id id = Isar.autoIncrement;

  @Index(unique: true, replace: true)
  late String playlistKey;

  @Index()
  late String sourceId;

  @Index()
  late String source;

  late String name;
  String? description;
  String? coverUrl;
  late List<String> trackKeys;
  late DateTime updatedAt;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'playlistKey': playlistKey,
    'sourceId': sourceId,
    'source': source,
    'name': name,
    'description': description,
    'coverUrl': coverUrl,
    'trackKeys': trackKeys,
    'updatedAt': updatedAt.toUtc().toIso8601String(),
  };

  static PlaylistRecord fromJson(Map<String, dynamic> json) {
    final source = json['source'] as String;
    final sourceId = json['sourceId'] as String;
    final rawKeys = json['trackKeys'] as List? ?? const [];
    return PlaylistRecord()
      ..playlistKey = (json['playlistKey'] as String?) ?? '$source:$sourceId'
      ..sourceId = sourceId
      ..source = source
      ..name = json['name'] as String
      ..description = json['description'] as String?
      ..coverUrl = json['coverUrl'] as String?
      ..trackKeys = rawKeys.whereType<String>().toList()
      ..updatedAt = json['updatedAt'] is String
          ? DateTime.parse(json['updatedAt'] as String)
          : json['updatedAt'] is int
          ? DateTime.fromMicrosecondsSinceEpoch(json['updatedAt'] as int)
          : DateTime.now().toUtc();
  }
}
