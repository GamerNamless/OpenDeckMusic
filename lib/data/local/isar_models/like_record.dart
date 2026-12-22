import 'package:isar_community/isar.dart';

part 'like_record.g.dart';

@collection
class LikeRecord {
  Id id = Isar.autoIncrement;

  @Index(unique: true, replace: true)
  late String likeKey;

  @Index()
  late String sourceId;

  @Index()
  late String source;

  late bool liked;
  late DateTime updatedAt;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'likeKey': likeKey,
    'sourceId': sourceId,
    'source': source,
    'liked': liked,
    'updatedAt': updatedAt.toUtc().toIso8601String(),
  };

  static LikeRecord fromJson(Map<String, dynamic> json) {
    final source = json['source'] as String;
    final sourceId = json['sourceId'] as String;
    return LikeRecord()
      ..likeKey = (json['likeKey'] as String?) ?? '$source:$sourceId'
      ..sourceId = sourceId
      ..source = source
      ..liked = (json['liked'] as bool?) ?? true
      ..updatedAt = json['updatedAt'] is String
          ? DateTime.parse(json['updatedAt'] as String)
          : json['updatedAt'] is int
          ? DateTime.fromMicrosecondsSinceEpoch(json['updatedAt'] as int)
          : DateTime.now().toUtc();
  }
}
