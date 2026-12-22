// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'like_record.dart';

// **************************************************************************
// IsarCollectionGenerator
// **************************************************************************

// coverage:ignore-file
// ignore_for_file: duplicate_ignore, non_constant_identifier_names, constant_identifier_names, invalid_use_of_protected_member, unnecessary_cast, prefer_const_constructors, lines_longer_than_80_chars, require_trailing_commas, inference_failure_on_function_invocation, unnecessary_parenthesis, unnecessary_raw_strings, unnecessary_null_checks, join_return_with_assignment, prefer_final_locals, avoid_js_rounded_ints, avoid_positional_boolean_parameters, always_specify_types, experimental_member_use

extension GetLikeRecordCollection on Isar {
  IsarCollection<LikeRecord> get likeRecords => this.collection();
}

const LikeRecordSchema = CollectionSchema(
  name: r'LikeRecord',
  id: 3434250975730780266,
  properties: {
    r'likeKey': PropertySchema(id: 0, name: r'likeKey', type: IsarType.string),
    r'liked': PropertySchema(id: 1, name: r'liked', type: IsarType.bool),
    r'source': PropertySchema(id: 2, name: r'source', type: IsarType.string),
    r'sourceId': PropertySchema(
      id: 3,
      name: r'sourceId',
      type: IsarType.string,
    ),
    r'updatedAt': PropertySchema(
      id: 4,
      name: r'updatedAt',
      type: IsarType.dateTime,
    ),
  },

  estimateSize: _likeRecordEstimateSize,
  serialize: _likeRecordSerialize,
  deserialize: _likeRecordDeserialize,
  deserializeProp: _likeRecordDeserializeProp,
  idName: r'id',
  indexes: {
    r'likeKey': IndexSchema(
      id: 391835088391029049,
      name: r'likeKey',
      unique: true,
      replace: true,
      properties: [
        IndexPropertySchema(
          name: r'likeKey',
          type: IndexType.hash,
          caseSensitive: true,
        ),
      ],
    ),
    r'sourceId': IndexSchema(
      id: 2155220942429093580,
      name: r'sourceId',
      unique: false,
      replace: false,
      properties: [
        IndexPropertySchema(
          name: r'sourceId',
          type: IndexType.hash,
          caseSensitive: true,
        ),
      ],
    ),
    r'source': IndexSchema(
      id: -836881197531269605,
      name: r'source',
      unique: false,
      replace: false,
      properties: [
        IndexPropertySchema(
          name: r'source',
          type: IndexType.hash,
          caseSensitive: true,
        ),
      ],
    ),
  },
  links: {},
  embeddedSchemas: {},

  getId: _likeRecordGetId,
  getLinks: _likeRecordGetLinks,
  attach: _likeRecordAttach,
  version: '3.4.1',
);

int _likeRecordEstimateSize(
  LikeRecord object,
  List<int> offsets,
  Map<Type, List<int>> allOffsets,
) {
  var bytesCount = offsets.last;
  bytesCount += 3 + object.likeKey.length * 3;
  bytesCount += 3 + object.source.length * 3;
  bytesCount += 3 + object.sourceId.length * 3;
  return bytesCount;
}

void _likeRecordSerialize(
  LikeRecord object,
  IsarWriter writer,
  List<int> offsets,
  Map<Type, List<int>> allOffsets,
) {
  writer.writeString(offsets[0], object.likeKey);
  writer.writeBool(offsets[1], object.liked);
  writer.writeString(offsets[2], object.source);
  writer.writeString(offsets[3], object.sourceId);
  writer.writeDateTime(offsets[4], object.updatedAt);
}

LikeRecord _likeRecordDeserialize(
  Id id,
  IsarReader reader,
  List<int> offsets,
  Map<Type, List<int>> allOffsets,
) {
  final object = LikeRecord();
  object.id = id;
  object.likeKey = reader.readString(offsets[0]);
  object.liked = reader.readBool(offsets[1]);
  object.source = reader.readString(offsets[2]);
  object.sourceId = reader.readString(offsets[3]);
  object.updatedAt = reader.readDateTime(offsets[4]);
  return object;
}

P _likeRecordDeserializeProp<P>(
  IsarReader reader,
  int propertyId,
  int offset,
  Map<Type, List<int>> allOffsets,
) {
  switch (propertyId) {
    case 0:
      return (reader.readString(offset)) as P;
    case 1:
      return (reader.readBool(offset)) as P;
    case 2:
      return (reader.readString(offset)) as P;
    case 3:
      return (reader.readString(offset)) as P;
    case 4:
      return (reader.readDateTime(offset)) as P;
    default:
      throw IsarError('Unknown property with id $propertyId');
  }
}

Id _likeRecordGetId(LikeRecord object) {
  return object.id;
}

List<IsarLinkBase<dynamic>> _likeRecordGetLinks(LikeRecord object) {
  return [];
}

void _likeRecordAttach(IsarCollection<dynamic> col, Id id, LikeRecord object) {
  object.id = id;
}

extension LikeRecordByIndex on IsarCollection<LikeRecord> {
  Future<LikeRecord?> getByLikeKey(String likeKey) {
    return getByIndex(r'likeKey', [likeKey]);
  }

  LikeRecord? getByLikeKeySync(String likeKey) {
    return getByIndexSync(r'likeKey', [likeKey]);
  }

  Future<bool> deleteByLikeKey(String likeKey) {
    return deleteByIndex(r'likeKey', [likeKey]);
  }

  bool deleteByLikeKeySync(String likeKey) {
    return deleteByIndexSync(r'likeKey', [likeKey]);
  }

  Future<List<LikeRecord?>> getAllByLikeKey(List<String> likeKeyValues) {
    final values = likeKeyValues.map((e) => [e]).toList();
    return getAllByIndex(r'likeKey', values);
  }

  List<LikeRecord?> getAllByLikeKeySync(List<String> likeKeyValues) {
    final values = likeKeyValues.map((e) => [e]).toList();
    return getAllByIndexSync(r'likeKey', values);
  }

  Future<int> deleteAllByLikeKey(List<String> likeKeyValues) {
    final values = likeKeyValues.map((e) => [e]).toList();
    return deleteAllByIndex(r'likeKey', values);
  }

  int deleteAllByLikeKeySync(List<String> likeKeyValues) {
    final values = likeKeyValues.map((e) => [e]).toList();
    return deleteAllByIndexSync(r'likeKey', values);
  }

  Future<Id> putByLikeKey(LikeRecord object) {
    return putByIndex(r'likeKey', object);
  }

  Id putByLikeKeySync(LikeRecord object, {bool saveLinks = true}) {
    return putByIndexSync(r'likeKey', object, saveLinks: saveLinks);
  }

  Future<List<Id>> putAllByLikeKey(List<LikeRecord> objects) {
    return putAllByIndex(r'likeKey', objects);
  }

  List<Id> putAllByLikeKeySync(
    List<LikeRecord> objects, {
    bool saveLinks = true,
  }) {
    return putAllByIndexSync(r'likeKey', objects, saveLinks: saveLinks);
  }
}

extension LikeRecordQueryWhereSort
    on QueryBuilder<LikeRecord, LikeRecord, QWhere> {
  QueryBuilder<LikeRecord, LikeRecord, QAfterWhere> anyId() {
    return QueryBuilder.apply(this, (query) {
      return query.addWhereClause(const IdWhereClause.any());
    });
  }
}

extension LikeRecordQueryWhere
    on QueryBuilder<LikeRecord, LikeRecord, QWhereClause> {
  QueryBuilder<LikeRecord, LikeRecord, QAfterWhereClause> idEqualTo(Id id) {
    return QueryBuilder.apply(this, (query) {
      return query.addWhereClause(IdWhereClause.between(lower: id, upper: id));
    });
  }

  QueryBuilder<LikeRecord, LikeRecord, QAfterWhereClause> idNotEqualTo(Id id) {
    return QueryBuilder.apply(this, (query) {
      if (query.whereSort == Sort.asc) {
        return query
            .addWhereClause(
              IdWhereClause.lessThan(upper: id, includeUpper: false),
            )
            .addWhereClause(
              IdWhereClause.greaterThan(lower: id, includeLower: false),
            );
      } else {
        return query
            .addWhereClause(
              IdWhereClause.greaterThan(lower: id, includeLower: false),
            )
            .addWhereClause(
              IdWhereClause.lessThan(upper: id, includeUpper: false),
            );
      }
    });
  }

  QueryBuilder<LikeRecord, LikeRecord, QAfterWhereClause> idGreaterThan(
    Id id, {
    bool include = false,
  }) {
    return QueryBuilder.apply(this, (query) {
      return query.addWhereClause(
        IdWhereClause.greaterThan(lower: id, includeLower: include),
      );
    });
  }

  QueryBuilder<LikeRecord, LikeRecord, QAfterWhereClause> idLessThan(
    Id id, {
    bool include = false,
  }) {
    return QueryBuilder.apply(this, (query) {
      return query.addWhereClause(
        IdWhereClause.lessThan(upper: id, includeUpper: include),
      );
    });
  }

  QueryBuilder<LikeRecord, LikeRecord, QAfterWhereClause> idBetween(
    Id lowerId,
    Id upperId, {
    bool includeLower = true,
    bool includeUpper = true,
  }) {
    return QueryBuilder.apply(this, (query) {
      return query.addWhereClause(
        IdWhereClause.between(
          lower: lowerId,
          includeLower: includeLower,
          upper: upperId,
          includeUpper: includeUpper,
        ),
      );
    });
  }

  QueryBuilder<LikeRecord, LikeRecord, QAfterWhereClause> likeKeyEqualTo(
    String likeKey,
  ) {
    return QueryBuilder.apply(this, (query) {
      return query.addWhereClause(
        IndexWhereClause.equalTo(indexName: r'likeKey', value: [likeKey]),
      );
    });
  }

  QueryBuilder<LikeRecord, LikeRecord, QAfterWhereClause> likeKeyNotEqualTo(
    String likeKey,
  ) {
    return QueryBuilder.apply(this, (query) {
      if (query.whereSort == Sort.asc) {
        return query
            .addWhereClause(
              IndexWhereClause.between(
                indexName: r'likeKey',
                lower: [],
                upper: [likeKey],
                includeUpper: false,
              ),
            )
            .addWhereClause(
              IndexWhereClause.between(
                indexName: r'likeKey',
                lower: [likeKey],
                includeLower: false,
                upper: [],
              ),
            );
      } else {
        return query
            .addWhereClause(
              IndexWhereClause.between(
                indexName: r'likeKey',
                lower: [likeKey],
                includeLower: false,
                upper: [],
              ),
            )
            .addWhereClause(
              IndexWhereClause.between(
                indexName: r'likeKey',
                lower: [],
                upper: [likeKey],
                includeUpper: false,
              ),
            );
      }
    });
  }

  QueryBuilder<LikeRecord, LikeRecord, QAfterWhereClause> sourceIdEqualTo(
    String sourceId,
  ) {
    return QueryBuilder.apply(this, (query) {
      return query.addWhereClause(
        IndexWhereClause.equalTo(indexName: r'sourceId', value: [sourceId]),
      );
    });
  }

  QueryBuilder<LikeRecord, LikeRecord, QAfterWhereClause> sourceIdNotEqualTo(
    String sourceId,
  ) {
    return QueryBuilder.apply(this, (query) {
      if (query.whereSort == Sort.asc) {
        return query
            .addWhereClause(
              IndexWhereClause.between(
                indexName: r'sourceId',
                lower: [],
                upper: [sourceId],
                includeUpper: false,
              ),
            )
            .addWhereClause(
              IndexWhereClause.between(
                indexName: r'sourceId',
                lower: [sourceId],
                includeLower: false,
                upper: [],
              ),
            );
      } else {
        return query
            .addWhereClause(
              IndexWhereClause.between(
                indexName: r'sourceId',
                lower: [sourceId],
                includeLower: false,
                upper: [],
              ),
            )
            .addWhereClause(
              IndexWhereClause.between(
                indexName: r'sourceId',
                lower: [],
                upper: [sourceId],
                includeUpper: false,
              ),
            );
      }
    });
  }

  QueryBuilder<LikeRecord, LikeRecord, QAfterWhereClause> sourceEqualTo(
    String source,
  ) {
    return QueryBuilder.apply(this, (query) {
      return query.addWhereClause(
        IndexWhereClause.equalTo(indexName: r'source', value: [source]),
      );
    });
  }

  QueryBuilder<LikeRecord, LikeRecord, QAfterWhereClause> sourceNotEqualTo(
    String source,
  ) {
    return QueryBuilder.apply(this, (query) {
      if (query.whereSort == Sort.asc) {
        return query
            .addWhereClause(
              IndexWhereClause.between(
                indexName: r'source',
                lower: [],
                upper: [source],
                includeUpper: false,
              ),
            )
            .addWhereClause(
              IndexWhereClause.between(
                indexName: r'source',
                lower: [source],
                includeLower: false,
                upper: [],
              ),
            );
      } else {
        return query
            .addWhereClause(
              IndexWhereClause.between(
                indexName: r'source',
                lower: [source],
                includeLower: false,
                upper: [],
              ),
            )
            .addWhereClause(
              IndexWhereClause.between(
                indexName: r'source',
                lower: [],
                upper: [source],
                includeUpper: false,
              ),
            );
      }
    });
  }
}

extension LikeRecordQueryFilter
    on QueryBuilder<LikeRecord, LikeRecord, QFilterCondition> {
  QueryBuilder<LikeRecord, LikeRecord, QAfterFilterCondition> idEqualTo(
    Id value,
  ) {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(
        FilterCondition.equalTo(property: r'id', value: value),
      );
    });
  }

  QueryBuilder<LikeRecord, LikeRecord, QAfterFilterCondition> idGreaterThan(
    Id value, {
    bool include = false,
  }) {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(
        FilterCondition.greaterThan(
          include: include,
          property: r'id',
          value: value,
        ),
      );
    });
  }

  QueryBuilder<LikeRecord, LikeRecord, QAfterFilterCondition> idLessThan(
    Id value, {
    bool include = false,
  }) {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(
        FilterCondition.lessThan(
          include: include,
          property: r'id',
          value: value,
        ),
      );
    });
  }

  QueryBuilder<LikeRecord, LikeRecord, QAfterFilterCondition> idBetween(
    Id lower,
    Id upper, {
    bool includeLower = true,
    bool includeUpper = true,
  }) {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(
        FilterCondition.between(
          property: r'id',
          lower: lower,
          includeLower: includeLower,
          upper: upper,
          includeUpper: includeUpper,
        ),
      );
    });
  }

  QueryBuilder<LikeRecord, LikeRecord, QAfterFilterCondition> likeKeyEqualTo(
    String value, {
    bool caseSensitive = true,
  }) {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(
        FilterCondition.equalTo(
          property: r'likeKey',
          value: value,
          caseSensitive: caseSensitive,
        ),
      );
    });
  }

  QueryBuilder<LikeRecord, LikeRecord, QAfterFilterCondition>
  likeKeyGreaterThan(
    String value, {
    bool include = false,
    bool caseSensitive = true,
  }) {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(
        FilterCondition.greaterThan(
          include: include,
          property: r'likeKey',
          value: value,
          caseSensitive: caseSensitive,
        ),
      );
    });
  }

  QueryBuilder<LikeRecord, LikeRecord, QAfterFilterCondition> likeKeyLessThan(
    String value, {
    bool include = false,
    bool caseSensitive = true,
  }) {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(
        FilterCondition.lessThan(
          include: include,
          property: r'likeKey',
          value: value,
          caseSensitive: caseSensitive,
        ),
      );
    });
  }

  QueryBuilder<LikeRecord, LikeRecord, QAfterFilterCondition> likeKeyBetween(
    String lower,
    String upper, {
    bool includeLower = true,
    bool includeUpper = true,
    bool caseSensitive = true,
  }) {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(
        FilterCondition.between(
          property: r'likeKey',
          lower: lower,
          includeLower: includeLower,
          upper: upper,
          includeUpper: includeUpper,
          caseSensitive: caseSensitive,
        ),
      );
    });
  }

  QueryBuilder<LikeRecord, LikeRecord, QAfterFilterCondition> likeKeyStartsWith(
    String value, {
    bool caseSensitive = true,
  }) {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(
        FilterCondition.startsWith(
          property: r'likeKey',
          value: value,
          caseSensitive: caseSensitive,
        ),
      );
    });
  }

  QueryBuilder<LikeRecord, LikeRecord, QAfterFilterCondition> likeKeyEndsWith(
    String value, {
    bool caseSensitive = true,
  }) {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(
        FilterCondition.endsWith(
          property: r'likeKey',
          value: value,
          caseSensitive: caseSensitive,
        ),
      );
    });
  }

  QueryBuilder<LikeRecord, LikeRecord, QAfterFilterCondition> likeKeyContains(
    String value, {
    bool caseSensitive = true,
  }) {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(
        FilterCondition.contains(
          property: r'likeKey',
          value: value,
          caseSensitive: caseSensitive,
        ),
      );
    });
  }

  QueryBuilder<LikeRecord, LikeRecord, QAfterFilterCondition> likeKeyMatches(
    String pattern, {
    bool caseSensitive = true,
  }) {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(
        FilterCondition.matches(
          property: r'likeKey',
          wildcard: pattern,
          caseSensitive: caseSensitive,
        ),
      );
    });
  }

  QueryBuilder<LikeRecord, LikeRecord, QAfterFilterCondition> likeKeyIsEmpty() {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(
        FilterCondition.equalTo(property: r'likeKey', value: ''),
      );
    });
  }

  QueryBuilder<LikeRecord, LikeRecord, QAfterFilterCondition>
  likeKeyIsNotEmpty() {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(
        FilterCondition.greaterThan(property: r'likeKey', value: ''),
      );
    });
  }

  QueryBuilder<LikeRecord, LikeRecord, QAfterFilterCondition> likedEqualTo(
    bool value,
  ) {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(
        FilterCondition.equalTo(property: r'liked', value: value),
      );
    });
  }

  QueryBuilder<LikeRecord, LikeRecord, QAfterFilterCondition> sourceEqualTo(
    String value, {
    bool caseSensitive = true,
  }) {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(
        FilterCondition.equalTo(
          property: r'source',
          value: value,
          caseSensitive: caseSensitive,
        ),
      );
    });
  }

  QueryBuilder<LikeRecord, LikeRecord, QAfterFilterCondition> sourceGreaterThan(
    String value, {
    bool include = false,
    bool caseSensitive = true,
  }) {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(
        FilterCondition.greaterThan(
          include: include,
          property: r'source',
          value: value,
          caseSensitive: caseSensitive,
        ),
      );
    });
  }

  QueryBuilder<LikeRecord, LikeRecord, QAfterFilterCondition> sourceLessThan(
    String value, {
    bool include = false,
    bool caseSensitive = true,
  }) {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(
        FilterCondition.lessThan(
          include: include,
          property: r'source',
          value: value,
          caseSensitive: caseSensitive,
        ),
      );
    });
  }

  QueryBuilder<LikeRecord, LikeRecord, QAfterFilterCondition> sourceBetween(
    String lower,
    String upper, {
    bool includeLower = true,
    bool includeUpper = true,
    bool caseSensitive = true,
  }) {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(
        FilterCondition.between(
          property: r'source',
          lower: lower,
          includeLower: includeLower,
          upper: upper,
          includeUpper: includeUpper,
          caseSensitive: caseSensitive,
        ),
      );
    });
  }

  QueryBuilder<LikeRecord, LikeRecord, QAfterFilterCondition> sourceStartsWith(
    String value, {
    bool caseSensitive = true,
  }) {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(
        FilterCondition.startsWith(
          property: r'source',
          value: value,
          caseSensitive: caseSensitive,
        ),
      );
    });
  }

  QueryBuilder<LikeRecord, LikeRecord, QAfterFilterCondition> sourceEndsWith(
    String value, {
    bool caseSensitive = true,
  }) {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(
        FilterCondition.endsWith(
          property: r'source',
          value: value,
          caseSensitive: caseSensitive,
        ),
      );
    });
  }

  QueryBuilder<LikeRecord, LikeRecord, QAfterFilterCondition> sourceContains(
    String value, {
    bool caseSensitive = true,
  }) {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(
        FilterCondition.contains(
          property: r'source',
          value: value,
          caseSensitive: caseSensitive,
        ),
      );
    });
  }

  QueryBuilder<LikeRecord, LikeRecord, QAfterFilterCondition> sourceMatches(
    String pattern, {
    bool caseSensitive = true,
  }) {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(
        FilterCondition.matches(
          property: r'source',
          wildcard: pattern,
          caseSensitive: caseSensitive,
        ),
      );
    });
  }

  QueryBuilder<LikeRecord, LikeRecord, QAfterFilterCondition> sourceIsEmpty() {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(
        FilterCondition.equalTo(property: r'source', value: ''),
      );
    });
  }

  QueryBuilder<LikeRecord, LikeRecord, QAfterFilterCondition>
  sourceIsNotEmpty() {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(
        FilterCondition.greaterThan(property: r'source', value: ''),
      );
    });
  }

  QueryBuilder<LikeRecord, LikeRecord, QAfterFilterCondition> sourceIdEqualTo(
    String value, {
    bool caseSensitive = true,
  }) {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(
        FilterCondition.equalTo(
          property: r'sourceId',
          value: value,
          caseSensitive: caseSensitive,
        ),
      );
    });
  }

  QueryBuilder<LikeRecord, LikeRecord, QAfterFilterCondition>
  sourceIdGreaterThan(
    String value, {
    bool include = false,
    bool caseSensitive = true,
  }) {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(
        FilterCondition.greaterThan(
          include: include,
          property: r'sourceId',
          value: value,
          caseSensitive: caseSensitive,
        ),
      );
    });
  }

  QueryBuilder<LikeRecord, LikeRecord, QAfterFilterCondition> sourceIdLessThan(
    String value, {
    bool include = false,
    bool caseSensitive = true,
  }) {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(
        FilterCondition.lessThan(
          include: include,
          property: r'sourceId',
          value: value,
          caseSensitive: caseSensitive,
        ),
      );
    });
  }

  QueryBuilder<LikeRecord, LikeRecord, QAfterFilterCondition> sourceIdBetween(
    String lower,
    String upper, {
    bool includeLower = true,
    bool includeUpper = true,
    bool caseSensitive = true,
  }) {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(
        FilterCondition.between(
          property: r'sourceId',
          lower: lower,
          includeLower: includeLower,
          upper: upper,
          includeUpper: includeUpper,
          caseSensitive: caseSensitive,
        ),
      );
    });
  }

  QueryBuilder<LikeRecord, LikeRecord, QAfterFilterCondition>
  sourceIdStartsWith(String value, {bool caseSensitive = true}) {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(
        FilterCondition.startsWith(
          property: r'sourceId',
          value: value,
          caseSensitive: caseSensitive,
        ),
      );
    });
  }

  QueryBuilder<LikeRecord, LikeRecord, QAfterFilterCondition> sourceIdEndsWith(
    String value, {
    bool caseSensitive = true,
  }) {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(
        FilterCondition.endsWith(
          property: r'sourceId',
          value: value,
          caseSensitive: caseSensitive,
        ),
      );
    });
  }

  QueryBuilder<LikeRecord, LikeRecord, QAfterFilterCondition> sourceIdContains(
    String value, {
    bool caseSensitive = true,
  }) {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(
        FilterCondition.contains(
          property: r'sourceId',
          value: value,
          caseSensitive: caseSensitive,
        ),
      );
    });
  }

  QueryBuilder<LikeRecord, LikeRecord, QAfterFilterCondition> sourceIdMatches(
    String pattern, {
    bool caseSensitive = true,
  }) {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(
        FilterCondition.matches(
          property: r'sourceId',
          wildcard: pattern,
          caseSensitive: caseSensitive,
        ),
      );
    });
  }

  QueryBuilder<LikeRecord, LikeRecord, QAfterFilterCondition>
  sourceIdIsEmpty() {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(
        FilterCondition.equalTo(property: r'sourceId', value: ''),
      );
    });
  }

  QueryBuilder<LikeRecord, LikeRecord, QAfterFilterCondition>
  sourceIdIsNotEmpty() {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(
        FilterCondition.greaterThan(property: r'sourceId', value: ''),
      );
    });
  }

  QueryBuilder<LikeRecord, LikeRecord, QAfterFilterCondition> updatedAtEqualTo(
    DateTime value,
  ) {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(
        FilterCondition.equalTo(property: r'updatedAt', value: value),
      );
    });
  }

  QueryBuilder<LikeRecord, LikeRecord, QAfterFilterCondition>
  updatedAtGreaterThan(DateTime value, {bool include = false}) {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(
        FilterCondition.greaterThan(
          include: include,
          property: r'updatedAt',
          value: value,
        ),
      );
    });
  }

  QueryBuilder<LikeRecord, LikeRecord, QAfterFilterCondition> updatedAtLessThan(
    DateTime value, {
    bool include = false,
  }) {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(
        FilterCondition.lessThan(
          include: include,
          property: r'updatedAt',
          value: value,
        ),
      );
    });
  }

  QueryBuilder<LikeRecord, LikeRecord, QAfterFilterCondition> updatedAtBetween(
    DateTime lower,
    DateTime upper, {
    bool includeLower = true,
    bool includeUpper = true,
  }) {
    return QueryBuilder.apply(this, (query) {
      return query.addFilterCondition(
        FilterCondition.between(
          property: r'updatedAt',
          lower: lower,
          includeLower: includeLower,
          upper: upper,
          includeUpper: includeUpper,
        ),
      );
    });
  }
}

extension LikeRecordQueryObject
    on QueryBuilder<LikeRecord, LikeRecord, QFilterCondition> {}

extension LikeRecordQueryLinks
    on QueryBuilder<LikeRecord, LikeRecord, QFilterCondition> {}

extension LikeRecordQuerySortBy
    on QueryBuilder<LikeRecord, LikeRecord, QSortBy> {
  QueryBuilder<LikeRecord, LikeRecord, QAfterSortBy> sortByLikeKey() {
    return QueryBuilder.apply(this, (query) {
      return query.addSortBy(r'likeKey', Sort.asc);
    });
  }

  QueryBuilder<LikeRecord, LikeRecord, QAfterSortBy> sortByLikeKeyDesc() {
    return QueryBuilder.apply(this, (query) {
      return query.addSortBy(r'likeKey', Sort.desc);
    });
  }

  QueryBuilder<LikeRecord, LikeRecord, QAfterSortBy> sortByLiked() {
    return QueryBuilder.apply(this, (query) {
      return query.addSortBy(r'liked', Sort.asc);
    });
  }

  QueryBuilder<LikeRecord, LikeRecord, QAfterSortBy> sortByLikedDesc() {
    return QueryBuilder.apply(this, (query) {
      return query.addSortBy(r'liked', Sort.desc);
    });
  }

  QueryBuilder<LikeRecord, LikeRecord, QAfterSortBy> sortBySource() {
    return QueryBuilder.apply(this, (query) {
      return query.addSortBy(r'source', Sort.asc);
    });
  }

  QueryBuilder<LikeRecord, LikeRecord, QAfterSortBy> sortBySourceDesc() {
    return QueryBuilder.apply(this, (query) {
      return query.addSortBy(r'source', Sort.desc);
    });
  }

  QueryBuilder<LikeRecord, LikeRecord, QAfterSortBy> sortBySourceId() {
    return QueryBuilder.apply(this, (query) {
      return query.addSortBy(r'sourceId', Sort.asc);
    });
  }

  QueryBuilder<LikeRecord, LikeRecord, QAfterSortBy> sortBySourceIdDesc() {
    return QueryBuilder.apply(this, (query) {
      return query.addSortBy(r'sourceId', Sort.desc);
    });
  }

  QueryBuilder<LikeRecord, LikeRecord, QAfterSortBy> sortByUpdatedAt() {
    return QueryBuilder.apply(this, (query) {
      return query.addSortBy(r'updatedAt', Sort.asc);
    });
  }

  QueryBuilder<LikeRecord, LikeRecord, QAfterSortBy> sortByUpdatedAtDesc() {
    return QueryBuilder.apply(this, (query) {
      return query.addSortBy(r'updatedAt', Sort.desc);
    });
  }
}

extension LikeRecordQuerySortThenBy
    on QueryBuilder<LikeRecord, LikeRecord, QSortThenBy> {
  QueryBuilder<LikeRecord, LikeRecord, QAfterSortBy> thenById() {
    return QueryBuilder.apply(this, (query) {
      return query.addSortBy(r'id', Sort.asc);
    });
  }

  QueryBuilder<LikeRecord, LikeRecord, QAfterSortBy> thenByIdDesc() {
    return QueryBuilder.apply(this, (query) {
      return query.addSortBy(r'id', Sort.desc);
    });
  }

  QueryBuilder<LikeRecord, LikeRecord, QAfterSortBy> thenByLikeKey() {
    return QueryBuilder.apply(this, (query) {
      return query.addSortBy(r'likeKey', Sort.asc);
    });
  }

  QueryBuilder<LikeRecord, LikeRecord, QAfterSortBy> thenByLikeKeyDesc() {
    return QueryBuilder.apply(this, (query) {
      return query.addSortBy(r'likeKey', Sort.desc);
    });
  }

  QueryBuilder<LikeRecord, LikeRecord, QAfterSortBy> thenByLiked() {
    return QueryBuilder.apply(this, (query) {
      return query.addSortBy(r'liked', Sort.asc);
    });
  }

  QueryBuilder<LikeRecord, LikeRecord, QAfterSortBy> thenByLikedDesc() {
    return QueryBuilder.apply(this, (query) {
      return query.addSortBy(r'liked', Sort.desc);
    });
  }

  QueryBuilder<LikeRecord, LikeRecord, QAfterSortBy> thenBySource() {
    return QueryBuilder.apply(this, (query) {
      return query.addSortBy(r'source', Sort.asc);
    });
  }

  QueryBuilder<LikeRecord, LikeRecord, QAfterSortBy> thenBySourceDesc() {
    return QueryBuilder.apply(this, (query) {
      return query.addSortBy(r'source', Sort.desc);
    });
  }

  QueryBuilder<LikeRecord, LikeRecord, QAfterSortBy> thenBySourceId() {
    return QueryBuilder.apply(this, (query) {
      return query.addSortBy(r'sourceId', Sort.asc);
    });
  }

  QueryBuilder<LikeRecord, LikeRecord, QAfterSortBy> thenBySourceIdDesc() {
    return QueryBuilder.apply(this, (query) {
      return query.addSortBy(r'sourceId', Sort.desc);
    });
  }

  QueryBuilder<LikeRecord, LikeRecord, QAfterSortBy> thenByUpdatedAt() {
    return QueryBuilder.apply(this, (query) {
      return query.addSortBy(r'updatedAt', Sort.asc);
    });
  }

  QueryBuilder<LikeRecord, LikeRecord, QAfterSortBy> thenByUpdatedAtDesc() {
    return QueryBuilder.apply(this, (query) {
      return query.addSortBy(r'updatedAt', Sort.desc);
    });
  }
}

extension LikeRecordQueryWhereDistinct
    on QueryBuilder<LikeRecord, LikeRecord, QDistinct> {
  QueryBuilder<LikeRecord, LikeRecord, QDistinct> distinctByLikeKey({
    bool caseSensitive = true,
  }) {
    return QueryBuilder.apply(this, (query) {
      return query.addDistinctBy(r'likeKey', caseSensitive: caseSensitive);
    });
  }

  QueryBuilder<LikeRecord, LikeRecord, QDistinct> distinctByLiked() {
    return QueryBuilder.apply(this, (query) {
      return query.addDistinctBy(r'liked');
    });
  }

  QueryBuilder<LikeRecord, LikeRecord, QDistinct> distinctBySource({
    bool caseSensitive = true,
  }) {
    return QueryBuilder.apply(this, (query) {
      return query.addDistinctBy(r'source', caseSensitive: caseSensitive);
    });
  }

  QueryBuilder<LikeRecord, LikeRecord, QDistinct> distinctBySourceId({
    bool caseSensitive = true,
  }) {
    return QueryBuilder.apply(this, (query) {
      return query.addDistinctBy(r'sourceId', caseSensitive: caseSensitive);
    });
  }

  QueryBuilder<LikeRecord, LikeRecord, QDistinct> distinctByUpdatedAt() {
    return QueryBuilder.apply(this, (query) {
      return query.addDistinctBy(r'updatedAt');
    });
  }
}

extension LikeRecordQueryProperty
    on QueryBuilder<LikeRecord, LikeRecord, QQueryProperty> {
  QueryBuilder<LikeRecord, int, QQueryOperations> idProperty() {
    return QueryBuilder.apply(this, (query) {
      return query.addPropertyName(r'id');
    });
  }

  QueryBuilder<LikeRecord, String, QQueryOperations> likeKeyProperty() {
    return QueryBuilder.apply(this, (query) {
      return query.addPropertyName(r'likeKey');
    });
  }

  QueryBuilder<LikeRecord, bool, QQueryOperations> likedProperty() {
    return QueryBuilder.apply(this, (query) {
      return query.addPropertyName(r'liked');
    });
  }

  QueryBuilder<LikeRecord, String, QQueryOperations> sourceProperty() {
    return QueryBuilder.apply(this, (query) {
      return query.addPropertyName(r'source');
    });
  }

  QueryBuilder<LikeRecord, String, QQueryOperations> sourceIdProperty() {
    return QueryBuilder.apply(this, (query) {
      return query.addPropertyName(r'sourceId');
    });
  }

  QueryBuilder<LikeRecord, DateTime, QQueryOperations> updatedAtProperty() {
    return QueryBuilder.apply(this, (query) {
      return query.addPropertyName(r'updatedAt');
    });
  }
}
