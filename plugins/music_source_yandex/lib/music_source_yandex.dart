import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:opendeck_kernel/kernel.dart';
import 'package:opendeck_music_source_api/music_source_api.dart';

/// Yandex Music source implementation.
///
/// Ad/promo elements (`TrackWithAds` where `itemType != "track"`, `track == null`,
/// `advertisement == true`, or promotional banners) are filtered inside [_filterAds]
/// so consumers always receive clean [Track] entities.
class YandexMusicSource implements MusicSource {
  YandexMusicSource({
    required http.Client httpClient,
    required TokenVault tokenVault,
    this.filterAdsEnabled = true,
    this.baseUrl = 'https://api.music.yandex.net',
  }) : _http = httpClient,
       _vault = tokenVault;

  static const sourceKey = 'yandex';
  static const _yandexClientHeader = 'YandexMusicAndroid/24023621';
  static const _downloadSignSalt = 'XGRlBW9FXlekgbPrRHuSiA';
  static const Duration _httpTimeout = Duration(seconds: 15);

  final http.Client _http;
  final TokenVault _vault;
  final String baseUrl;

  @override
  final bool filterAdsEnabled;

  @override
  String get id => sourceKey;

  @override
  String get displayName => 'Яндекс.Музыка';

  @override
  Set<PluginCapability> get capabilities => const {
    PluginCapability.recommendations,
    PluginCapability.likes,
    PluginCapability.playlists,
    PluginCapability.search,
    PluginCapability.directStream,
  };

  @override
  Future<bool> isAuthenticated() async {
    final session = await _vault.readSession(id);
    return session != null &&
        session.accessToken.isNotEmpty &&
        !session.isExpired;
  }

  @override
  Future<void> authenticate(AuthPresenter presenter) async {
    final result = await presenter.presentAuth(
      AuthRequest(
        sourceId: id,
        authorizationUrl: Uri.parse(
          'https://oauth.yandex.ru/authorize?response_type=token&client_id=23cabbbdc6cd418abb4b39c32c41195d',
        ),
        redirectUriPrefix: 'https://music.yandex.ru/',
      ),
    );
    if (result == null) return;

    final rawToken =
        result.manualToken ?? _extractAccessToken(result.callbackUri);
    final token = _cleanToken(rawToken);
    if (token == null || token.isEmpty) {
      throw StateError(
        'Не удалось извлечь OAuth-токен Яндекс.Музыки. '
        'Вставьте URL с #access_token=... или сам токен (y0_...).',
      );
    }

    String? uid;
    try {
      final status = await _getJson('/account/status', tokenOverride: token);
      final account = status['result']?['account'] as Map<String, dynamic>?;
      uid = account?['uid']?.toString();
      if ((uid == null || uid.isEmpty) &&
          account != null &&
          account.containsKey('serviceAvailable')) {
        throw StateError(
          'Токен Яндекс.Музыки не принят (анонимная сессия). '
          'Проверьте, что вставлен действующий OAuth-токен (y0_...).',
        );
      }
    } on _YandexAuthRejectedException catch (authError) {
      throw StateError(authError.message);
    } on StateError {
      rethrow;
    } catch (_) {
      // Transient network errors or offline test mocks do not block saving.
    }

    await _vault.saveSession(
      id,
      AuthSession(accessToken: token, accountId: uid),
    );
  }

  @override
  Future<void> logout() => _vault.deleteSession(id);

  @override
  Stream<Track> getRecommendations() {
    return _filterAds(_fetchRawWaveSequence());
  }

  /// Exposes the plugin-level [_filterAds] pipeline for direct unit testing
  /// against real `TrackWithAds` API payloads.
  Stream<Track> filterRawRecommendations(Stream<Map<String, dynamic>> raw) =>
      _filterAds(raw);

  Stream<Track> _filterAds(Stream<Map<String, dynamic>> raw) async* {
    await for (final item in raw) {
      final track = _mapAndFilterItem(item);
      if (track != null) {
        yield track;
      }
    }
  }

  Track? _mapAndFilterItem(
    Map<String, dynamic> raw, {
    bool applyAdFilter = true,
  }) {
    final itemType = (raw['itemType'] as String?)?.toLowerCase();
    final isWrapped = raw.containsKey('track') || itemType != null;
    final wrapperType =
        itemType ?? (isWrapped ? (raw['type'] as String?)?.toLowerCase() : null);
    final trackMap = isWrapped ? raw['track'] : raw;

    if (trackMap is! Map<String, dynamic>) {
      return null;
    }

    final shouldFilter = applyAdFilter && filterAdsEnabled;
    if (shouldFilter) {
      if (wrapperType != null && wrapperType != 'track') {
        return null;
      }
      if (_isAdFlagged(raw) || _isAdFlagged(trackMap)) {
        return null;
      }
      final trackType = (trackMap['type'] as String?)?.toLowerCase();
      if (trackType != null &&
          trackType != 'music' &&
          trackType != 'track') {
        return null;
      }
      if (trackMap['available'] == false) {
        return null;
      }
    }

    final trackId = trackMap['id']?.toString();
    final title = (trackMap['title'] as String?)?.trim() ?? '';
    if (trackId == null || trackId.isEmpty || title.isEmpty) {
      return null;
    }

    final artistsRaw = trackMap['artists'];
    final artistNames = <String>[];
    if (artistsRaw is List) {
      for (final artist in artistsRaw) {
        if (artist is Map && artist['name'] is String) {
          final name = (artist['name'] as String).trim();
          if (name.isNotEmpty) artistNames.add(name);
        }
      }
    }
    if (shouldFilter && artistNames.isEmpty) {
      return null;
    }

    final durationMs = (trackMap['durationMs'] as num?)?.toInt();
    if (shouldFilter && durationMs != null && durationMs < 15000) {
      return null;
    }

    String? albumTitle;
    String? coverUrl;
    int? year;
    String? label;
    final tags = <String>{};

    final albumsRaw = trackMap['albums'];
    if (albumsRaw is List && albumsRaw.isNotEmpty && albumsRaw.first is Map) {
      final firstAlbum = albumsRaw.first as Map;
      albumTitle = firstAlbum['title'] as String?;
      coverUrl = _normalizeCoverUri(firstAlbum['coverUri'] as String?);
      year = (firstAlbum['year'] as num?)?.toInt();
      final genre = (firstAlbum['genre'] as String?)?.trim();
      if (genre != null && genre.isNotEmpty) {
        tags.add(genre.toLowerCase());
      }
      final metaType = (firstAlbum['type'] as String?)?.trim();
      if (metaType != null &&
          metaType.isNotEmpty &&
          metaType != 'music' &&
          metaType != 'album') {
        tags.add(metaType.toLowerCase());
      }
      final labelsRaw = firstAlbum['labels'];
      if (labelsRaw is List && labelsRaw.isNotEmpty) {
        final firstLabel = labelsRaw.first;
        if (firstLabel is Map && firstLabel['name'] is String) {
          label = (firstLabel['name'] as String).trim();
        } else if (firstLabel is String && firstLabel.trim().isNotEmpty) {
          label = firstLabel.trim();
        }
      }
    }
    coverUrl ??= _normalizeCoverUri(trackMap['coverUri'] as String?);

    // Additional rich metadata from Yandex track payload
    if (artistsRaw is List) {
      for (final artist in artistsRaw) {
        if (artist is Map && artist['genres'] is List) {
          for (final g in (artist['genres'] as List).whereType<String>()) {
            final clean = g.trim().toLowerCase();
            if (clean.isNotEmpty) tags.add(clean);
          }
        }
      }
    }
    final major = trackMap['major'];
    if ((label == null || label.isEmpty) &&
        major is Map &&
        major['name'] is String) {
      final majorName = (major['name'] as String).trim();
      if (majorName.isNotEmpty) label = majorName;
    }
    final contentWarning =
        (trackMap['contentWarning'] as String?)?.toLowerCase() ?? '';
    final disclaimers = trackMap['disclaimers'];
    final explicit =
        contentWarning == 'explicit' ||
        (disclaimers is List &&
            disclaimers.any(
              (d) => d.toString().toLowerCase().contains('explicit'),
            ));
    final versionTag = (trackMap['version'] as String?)?.trim();
    if (versionTag != null && versionTag.isNotEmpty) {
      final lower = versionTag.toLowerCase();
      if (lower.contains('remix')) tags.add('remix');
      if (lower.contains('live')) tags.add('live');
      if (lower.contains('acoustic')) tags.add('acoustic');
    }

    return Track(
      sourceId: trackId,
      source: id,
      title: title,
      artist: artistNames.isEmpty ? 'Unknown Artist' : artistNames.join(', '),
      album: albumTitle,
      coverUrl: coverUrl,
      durationMs: durationMs,
      tags: List<String>.unmodifiable(tags),
      year: year,
      explicit: explicit,
      label: label,
    );
  }

  static bool _isAdFlagged(Map<String, dynamic> map) {
    if (map['advertisement'] == true ||
        map['isAd'] == true ||
        map['promo'] == true ||
        map['isPromo'] == true ||
        map['sponsored'] == true) {
      return true;
    }
    final adParams = map['adParams'];
    if (adParams is Map && adParams.isNotEmpty) {
      return true;
    }
    return false;
  }

  Stream<Map<String, dynamic>> _fetchRawWaveSequence() async* {
    final seenIds = <String>{};
    final seenCursors = <String>{};
    String? queueCursor;

    // Truly continuous lazy wave generator (zero artificial 4/10 batch cap):
    // yields fresh batches via `?queue=<lastTrackId>` for as long as the caller
    // keeps pulling, stopping cleanly when Yandex returns empty or duplicates.
    while (true) {
      final path = queueCursor == null
          ? '/rotor/station/user:onyourwave/tracks'
          : '/rotor/station/user:onyourwave/tracks?queue=$queueCursor';
      final json = await _getJson(path);
      final sequence = json['result']?['sequence'];
      if (sequence is! List || sequence.isEmpty) break;

      var addedInBatch = 0;
      String? lastTrackId;
      for (final item in sequence) {
        if (item is! Map<String, dynamic>) continue;
        final inner = item['track'];
        final idStr =
            inner is Map ? inner['id']?.toString() : item['id']?.toString();
        if (idStr != null && idStr.isNotEmpty) {
          lastTrackId = idStr;
          if (!seenIds.add(idStr)) continue;
          addedInBatch++;
        }
        yield item;
      }

      if (addedInBatch == 0 ||
          sequence.length < 3 ||
          lastTrackId == null ||
          !seenCursors.add(lastTrackId)) {
        break;
      }
      queueCursor = lastTrackId;
    }

    // Fallback to chart tracks if personal wave returned nothing (e.g. new account).
    if (seenIds.isEmpty) {
      try {
        final chart = await _getJson('/landing3/chart');
        final chartTracks = chart['result']?['chart']?['tracks'];
        if (chartTracks is List) {
          for (final item in chartTracks.whereType<Map<String, dynamic>>()) {
            yield item;
          }
        }
      } catch (_) {
        // Ignore fallback failure if primary station already returned empty.
      }
    }
  }

  static const int _trackBatchSize = 150;
  static const int _parallelBatchConcurrency = 4;

  Future<List<Map<String, dynamic>>> _fetchTracksChunk(List<String> chunk) async {
    final details = await _postForm(
      '/tracks',
      <String, String>{'track-ids': chunk.join(',')},
    );
    final list = details['result'];
    if (list is! List) return const <Map<String, dynamic>>[];
    return list.whereType<Map<String, dynamic>>().toList();
  }

  @override
  Stream<Track> getLiked() async* {
    final uid = await _requireUid();
    final json = await _getJson('/users/$uid/likes/tracks');
    final trackRefs = json['result']?['library']?['tracks'];
    if (trackRefs is! List || trackRefs.isEmpty) return;

    final ids = trackRefs
        .whereType<Map<String, dynamic>>()
        .map((e) {
          final idStr = e['id']?.toString();
          final albumId = e['albumId']?.toString();
          if (idStr == null || idStr.isEmpty) return null;
          return (albumId != null && albumId.isNotEmpty)
              ? '$idStr:$albumId'
              : idStr;
        })
        .whereType<String>()
        .toList();
    if (ids.isEmpty) return;

    // Split ALL liked track IDs into chunks of 150 and fetch up to 4 chunks in
    // parallel (600 tracks per round, zero limit) while preserving order!
    final chunks = <List<String>>[
      for (var offset = 0; offset < ids.length; offset += _trackBatchSize)
        ids.sublist(
          offset,
          offset + _trackBatchSize < ids.length
              ? offset + _trackBatchSize
              : ids.length,
        ),
    ];

    for (var i = 0; i < chunks.length; i += _parallelBatchConcurrency) {
      final groupEnd = i + _parallelBatchConcurrency < chunks.length
          ? i + _parallelBatchConcurrency
          : chunks.length;
      final group = chunks.sublist(i, groupEnd);
      final batches = await Future.wait(group.map(_fetchTracksChunk));

      for (final batch in batches) {
        for (final item in batch) {
          final track = _mapAndFilterItem(item, applyAdFilter: false);
          if (track != null) {
            yield track.copyWith(isLiked: true);
          }
        }
      }
    }
  }

  @override
  Future<List<Playlist>> getUserPlaylists() async {
    final uid = await _requireUid();
    final playlists = <Playlist>[];
    final seenIds = <String>{};

    String? extractPlaylistCover(Map<String, dynamic> pl) {
      final og = pl['ogImage'] as String?;
      if (og != null && og.isNotEmpty) return _normalizeCoverUri(og);
      final cover = pl['cover'];
      if (cover is Map) {
        final uri = cover['uri'] as String?;
        if (uri != null && uri.isNotEmpty) return _normalizeCoverUri(uri);
        final itemsUri = cover['itemsUri'];
        if (itemsUri is List && itemsUri.isNotEmpty && itemsUri.first is String) {
          return _normalizeCoverUri(itemsUri.first as String);
        }
      }
      return null;
    }

    void addPlaylistMap(Map<String, dynamic> pl) {
      final kind = pl['kind']?.toString();
      final ownerUid = pl['owner']?['uid']?.toString() ?? pl['uid']?.toString();
      final uuid = pl['playlistUuid']?.toString();
      final rawId = (kind != null && kind.isNotEmpty)
          ? (ownerUid != null && ownerUid.isNotEmpty && ownerUid != uid
                ? '$ownerUid:$kind'
                : kind)
          : (uuid ?? '');
      if (rawId.isEmpty || !seenIds.add(rawId)) return;

      final trackCount = (pl['trackCount'] as num?)?.toInt();
      final desc = (pl['description'] as String?)?.trim();
      final displayDesc = (desc != null && desc.isNotEmpty)
          ? desc
          : (trackCount != null ? '$trackCount треков' : null);

      playlists.add(
        Playlist(
          id: rawId,
          source: id,
          name: (pl['title'] as String?) ?? 'Без названия',
          description: displayDesc,
          coverUrl: extractPlaylistCover(pl),
        ),
      );
    }

    // 1. User's own created playlists.
    try {
      final ownJson = await _getJson('/users/$uid/playlists/list');
      final ownList = ownJson['result'];
      if (ownList is List) {
        for (final pl in ownList.whereType<Map<String, dynamic>>()) {
          addPlaylistMap(pl);
        }
      }
    } catch (_) {}

    // 2. Liked / saved editorial & other users' playlists.
    try {
      final likedJson = await _getJson('/users/$uid/likes/playlists');
      final likedList = likedJson['result'];
      if (likedList is List) {
        for (final entry in likedList.whereType<Map<String, dynamic>>()) {
          final pl = entry['playlist'] is Map<String, dynamic>
              ? entry['playlist'] as Map<String, dynamic>
              : entry;
          addPlaylistMap(pl);
        }
      }
    } catch (_) {}

    // 3. Personal generated playlists (Плейлист дня, Дежавю, Премьера, Тайник).
    try {
      final feedJson = await _getJson('/feed');
      final generated = feedJson['result']?['generatedPlaylists'];
      if (generated is List) {
        for (final entry in generated.whereType<Map<String, dynamic>>()) {
          final data = entry['data'];
          if (data is Map<String, dynamic>) {
            addPlaylistMap(data);
          }
        }
      }
    } catch (_) {}

    return playlists;
  }

  /// Creates a new cloud playlist in the user's Yandex Music account.
  Future<Playlist> createPlaylist(
    String title, {
    String? description,
    bool isPublic = false,
  }) async {
    final uid = await _requireUid();
    final json = await _postForm('/users/$uid/playlists/create', <String, String>{
      'title': title.trim(),
      'visibility': isPublic ? 'public' : 'private',
    });
    final pl = json['result'] as Map<String, dynamic>? ?? const {};
    final kind = pl['kind']?.toString() ?? '';
    return Playlist(
      id: kind,
      source: id,
      name: (pl['title'] as String?) ?? title.trim(),
      description: description ?? '0 треков',
      coverUrl: _normalizeCoverUri(pl['ogImage'] as String?),
    );
  }

  /// Appends [track] to a user-owned Yandex Music playlist (`kind`).
  Future<void> addTrackToPlaylist(String playlistId, Track track) async {
    final uid = await _requireUid();
    late final String kind;
    if (playlistId.contains(':')) {
      final parts = playlistId.split(':');
      final ownerUid = parts.first.trim();
      if (ownerUid.isNotEmpty && ownerUid != uid) {
        throw StateError(
          'Нельзя добавлять треки в чужой плейлист Яндекс.Музыки ($playlistId).',
        );
      }
      kind = parts.sublist(1).join(':');
    } else {
      kind = playlistId;
    }
    final plJson = await _getJson('/users/$uid/playlists/$kind');
    final pl = plJson['result'] as Map<String, dynamic>? ?? const {};
    final revision = (pl['revision'] as num?)?.toInt() ?? 1;

    final trackEntry = <String, dynamic>{'id': track.sourceId};
    final diff = jsonEncode([
      {
        'op': 'insert',
        'at': 0,
        'tracks': [trackEntry],
      },
    ]);

    await _postForm('/users/$uid/playlists/$kind/change', <String, String>{
      'diff': diff,
      'revision': '$revision',
    });
  }

  @override
  Future<Playlist> getPlaylist(String playlistId) async {
    final currentUid = await _requireUid();
    final bool isUuid =
        !playlistId.contains(':') && int.tryParse(playlistId) == null;

    Future<Map<String, dynamic>> fetchPlaylistJson() async {
      if (isUuid) {
        return _getJson('/playlist/$playlistId');
      }
      final String ownerUid;
      final String kind;
      if (playlistId.contains(':')) {
        final parts = playlistId.split(':');
        ownerUid = parts.first;
        kind = parts.sublist(1).join(':');
      } else {
        ownerUid = currentUid;
        kind = playlistId;
      }

      var primary = await _getJson('/users/$ownerUid/playlists/$kind');
      final primaryTracks = primary['result']?['tracks'];
      if (primaryTracks is! List || primaryTracks.isEmpty) {
        try {
          final rich = await _getJson(
            '/users/$ownerUid/playlists/$kind?rich-tracks=true',
          );
          final richTracks = rich['result']?['tracks'];
          if (richTracks is List && richTracks.isNotEmpty) {
            primary = rich;
          }
        } catch (_) {}
      }
      if ((primary['result']?['tracks'] is! List ||
              (primary['result']?['tracks'] as List).isEmpty) &&
          ownerUid != currentUid) {
        try {
          final fallback = await _getJson('/users/$currentUid/playlists/$kind');
          final fbTracks = fallback['result']?['tracks'];
          if (fbTracks is List && fbTracks.isNotEmpty) {
            primary = fallback;
          }
        } catch (_) {}
      }
      return primary;
    }

    final json = await fetchPlaylistJson();
    final pl = json['result'] as Map<String, dynamic>? ?? const {};
    final rawTracks = pl['tracks'] as List? ?? const [];

    final slots = List<Track?>.filled(rawTracks.length, null);
    final stubRequestIds = <String>[];
    final stubSlotByTrackId = <String, List<int>>{};

    for (var i = 0; i < rawTracks.length; i++) {
      final item = rawTracks[i];
      if (item is! Map<String, dynamic>) continue;

      final mapped = _mapAndFilterItem(item, applyAdFilter: false);
      if (mapped != null) {
        slots[i] = mapped;
        continue;
      }

      // Stub item: {"id": 12345, "albumId": 67890}, {"trackId": ...}, or {"track": {"id": ...}}.
      final nestedTrack = item['track'];
      final rawId =
          (item['id'] ??
                  item['trackId'] ??
                  (nestedTrack is Map ? nestedTrack['id'] : null))
              ?.toString();
      if (rawId == null || rawId.isEmpty) continue;
      final albumId =
          (item['albumId'] ??
                  (nestedTrack is Map ? nestedTrack['albumId'] : null))
              ?.toString();
      final compoundId = (albumId != null && albumId.isNotEmpty)
          ? '$rawId:$albumId'
          : rawId;
      stubRequestIds.add(compoundId);
      stubSlotByTrackId.putIfAbsent(rawId, () => <int>[]).add(i);
    }

    // Batch-fetch ALL missing stub track metadata in parallel chunks of 150.
    final chunks = <List<String>>[
      for (var offset = 0;
          offset < stubRequestIds.length;
          offset += _trackBatchSize)
        stubRequestIds.sublist(
          offset,
          offset + _trackBatchSize < stubRequestIds.length
              ? offset + _trackBatchSize
              : stubRequestIds.length,
        ),
    ];

    for (var i = 0; i < chunks.length; i += _parallelBatchConcurrency) {
      final groupEnd = i + _parallelBatchConcurrency < chunks.length
          ? i + _parallelBatchConcurrency
          : chunks.length;
      final batches = await Future.wait(
        chunks.sublist(i, groupEnd).map(_fetchTracksChunk),
      );
      for (final batch in batches) {
        for (final item in batch) {
          final track = _mapAndFilterItem(item, applyAdFilter: false);
          if (track == null) continue;
          final indices = stubSlotByTrackId[track.sourceId];
          if (indices != null) {
            for (final idx in indices) {
              slots[idx] = track;
            }
          }
        }
      }
    }

    final tracks = slots.whereType<Track>().toList();

    return Playlist(
      id: playlistId,
      source: id,
      name: (pl['title'] as String?) ?? 'Плейлист',
      description: pl['description'] as String?,
      coverUrl: _normalizeCoverUri(pl['ogImage'] as String?),
      tracks: tracks,
    );
  }

  @override
  Future<List<Track>> search(String query) async {
    if (query.trim().isEmpty) return const <Track>[];
    final encoded = Uri.encodeQueryComponent(query.trim());
    final tracks = <Track>[];
    final seenIds = <String>{};

    // Fetch up to 3 pages (~60 tracks) instead of stopping at page 0.
    for (var page = 0; page < 3; page++) {
      final json = await _getJson('/search?text=$encoded&type=track&page=$page');
      final results = json['result']?['tracks']?['results'];
      if (results is! List || results.isEmpty) break;
      var added = 0;
      for (final item in results.whereType<Map<String, dynamic>>()) {
        final track = _mapAndFilterItem(item, applyAdFilter: false);
        if (track != null && seenIds.add(track.sourceId)) {
          tracks.add(track);
          added++;
        }
      }
      if (added == 0 || results.length < 15) break;
    }
    return tracks;
  }

  @override
  Future<Track> getTrack(String trackId) async {
    final json = await _getJson('/tracks/$trackId');
    final list = json['result'];
    if (list is List && list.isNotEmpty && list.first is Map<String, dynamic>) {
      final track = _mapAndFilterItem(
        list.first as Map<String, dynamic>,
        applyAdFilter: false,
      );
      if (track != null) return track;
    }
    throw StateError('Yandex Music track "$trackId" not found.');
  }

  @override
  Future<void> toggleLike(String trackId, {required bool liked}) async {
    final uid = await _requireUid();
    final endpoint = liked
        ? '/users/$uid/likes/tracks/add-multiple'
        : '/users/$uid/likes/tracks/remove';
    await _postForm(endpoint, <String, String>{'track-ids': trackId});
  }

  @override
  Future<PlaybackSource> resolvePlayback(String trackId) async {
    try {
      final info = await _getJson('/tracks/$trackId/download-info');
      final items = info['result'];
      if (items is! List || items.isEmpty) {
        return const UnavailablePlaybackSource('No download info returned.');
      }
      final best = items
          .whereType<Map<String, dynamic>>()
          .where((e) => e['direct'] == true || e['downloadInfoUrl'] is String)
          .toList()
        ..sort((a, b) {
          // Prefer full tracks over 30s previews, MP3 over exotic codecs, then highest bitrate.
          final aPreview = a['preview'] == true ? 1 : 0;
          final bPreview = b['preview'] == true ? 1 : 0;
          if (aPreview != bPreview) return aPreview.compareTo(bPreview);

          final aMp3 = (a['codec'] as String?)?.toLowerCase() == 'mp3' ? 0 : 1;
          final bMp3 = (b['codec'] as String?)?.toLowerCase() == 'mp3' ? 0 : 1;
          if (aMp3 != bMp3) return aMp3.compareTo(bMp3);

          return ((b['bitrateInKbps'] as num?) ?? 0).compareTo(
            (a['bitrateInKbps'] as num?) ?? 0,
          );
        });
      if (best.isEmpty) {
        return const UnavailablePlaybackSource('No playable stream variant.');
      }

      Object? lastError;
      for (final variant in best) {
        final urlStr = variant['downloadInfoUrl'] as String?;
        if (urlStr == null || urlStr.isEmpty) continue;

        final isDirectFlag = variant['direct'] == true;
        final isYandexDescriptor =
            !isDirectFlag ||
            urlStr.contains('download-info') ||
            urlStr.contains('file-info') ||
            urlStr.contains('api.music.yandex.net') ||
            urlStr.contains('storage.mds.yandex.net');

        if (!isYandexDescriptor) {
          return DirectStreamSource(Uri.parse(urlStr));
        }

        try {
          final signedUri = await _resolveDownloadInfoUrl(urlStr);
          return DirectStreamSource(
            signedUri,
            headers: const <String, String>{
              'User-Agent': _yandexClientHeader,
            },
          );
        } catch (err) {
          lastError = err;
          // Try next bitrate/codec variant before giving up.
        }
      }

      return UnavailablePlaybackSource(
        'Yandex playback resolution failed: ${lastError ?? "no valid download-info variant"}',
      );
    } catch (error) {
      return UnavailablePlaybackSource('Yandex playback resolution failed: $error');
    }
  }

  /// Resolves Yandex's 2-step `download-info` XML/JSON descriptor into a signed
  /// direct MP3/AAC stream URL: `https://<host>/get-mp3/<md5>/<ts><path>`.
  ///
  /// Fetches [downloadInfoUrl] WITHOUT mutating its query parameters so signed
  /// URLs on `api.music.yandex.net` / `storage.mds.yandex.net` always verify.
  Future<Uri> _resolveDownloadInfoUrl(String downloadInfoUrl) async {
    final infoUri = Uri.parse(downloadInfoUrl);
    final token = (await _vault.readSession(id))?.accessToken;
    final response = await _http
        .get(
          infoUri,
          headers: <String, String>{
            if (token != null && token.isNotEmpty) 'Authorization': 'OAuth $token',
            'X-Yandex-Music-Client': _yandexClientHeader,
            'Accept': 'application/xml, application/json, */*',
          },
        )
        .timeout(_httpTimeout);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw http.ClientException(
        'Yandex download-info error (${response.statusCode})',
        infoUri,
      );
    }

    final bodyText = utf8.decode(response.bodyBytes, allowMalformed: true).trim();
    String? host;
    String? path;
    String? ts;
    String? s;

    if (bodyText.startsWith('{')) {
      final map = jsonDecode(bodyText) as Map<String, dynamic>;
      // Some newer Yandex endpoints return a direct `url` / `src` inside JSON.
      final directUrl =
          (map['url'] as String?) ??
          (map['src'] as String?) ??
          (map['result']?['downloadInfo']?['url'] as String?);
      if (directUrl != null &&
          (directUrl.startsWith('http://') || directUrl.startsWith('https://'))) {
        return Uri.parse(directUrl);
      }
      final inner = map['result'] is Map<String, dynamic>
          ? map['result'] as Map<String, dynamic>
          : map;
      host = inner['host']?.toString();
      path = inner['path']?.toString();
      ts = inner['ts']?.toString();
      s = inner['s']?.toString();
    } else {
      host = _extractXmlTag(bodyText, 'host');
      path = _extractXmlTag(bodyText, 'path');
      ts = _extractXmlTag(bodyText, 'ts');
      s = _extractXmlTag(bodyText, 's');
    }

    if (host == null ||
        host.isEmpty ||
        path == null ||
        path.isEmpty ||
        ts == null ||
        ts.isEmpty ||
        s == null ||
        s.isEmpty) {
      throw StateError('Incomplete Yandex download-info payload.');
    }

    final pathWithoutLeadingSlash =
        path.startsWith('/') ? path.substring(1) : path;
    final normalizedPath = path.startsWith('/') ? path : '/$path';
    final sign = md5
        .convert(utf8.encode('$_downloadSignSalt$pathWithoutLeadingSlash$s'))
        .toString();

    return Uri.parse('https://$host/get-mp3/$sign/$ts$normalizedPath');
  }

  static String? _extractXmlTag(String xml, String tag) {
    final match = RegExp(
      '<$tag>(.*?)</$tag>',
      dotAll: true,
    ).firstMatch(xml);
    return match?.group(1)?.trim();
  }

  Future<String> _requireUid() async {
    final session = await _vault.readSession(id);
    if (session == null || session.accessToken.isEmpty) {
      throw StateError('Yandex Music is not authenticated.');
    }
    if (session.accountId != null && session.accountId!.isNotEmpty) {
      return session.accountId!;
    }
    final status = await _getJson('/account/status');
    final uid = status['result']?['account']?['uid']?.toString();
    if (uid == null || uid.isEmpty) {
      throw StateError('Unable to resolve Yandex account UID.');
    }
    await _vault.saveSession(
      id,
      AuthSession(
        accessToken: session.accessToken,
        refreshToken: session.refreshToken,
        expiresAt: session.expiresAt,
        accountId: uid,
      ),
    );
    return uid;
  }

  Future<Map<String, dynamic>> _getJson(
    String path, {
    String? tokenOverride,
  }) async {
    final token = tokenOverride ?? (await _vault.readSession(id))?.accessToken;
    if (token == null || token.isEmpty) {
      throw StateError('Yandex Music is not authenticated.');
    }
    final response = await _http
        .get(
          Uri.parse('$baseUrl$path'),
          headers: <String, String>{
            'Authorization': 'OAuth $token',
            'X-Yandex-Music-Client': _yandexClientHeader,
            'Accept': 'application/json',
            'Accept-Language': 'ru',
          },
        )
        .timeout(_httpTimeout);
    if (response.statusCode == 401 || response.statusCode == 403) {
      throw _YandexAuthRejectedException(
        'Яндекс.Музыка отклонила токен (HTTP ${response.statusCode}). '
        'Переподключите аккаунт с действующим OAuth-токеном (y0_...).',
      );
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw http.ClientException(
        'Yandex Music API error (${response.statusCode})',
        Uri.parse('$baseUrl$path'),
      );
    }
    final decoded = jsonDecode(
      utf8.decode(response.bodyBytes, allowMalformed: true),
    );
    if (decoded is! Map<String, dynamic>) {
      throw FormatException(
        'Yandex Music API returned non-object JSON for $path',
      );
    }
    return decoded;
  }

  Future<Map<String, dynamic>> _postForm(
    String path,
    Map<String, String> body,
  ) async {
    final token = (await _vault.readSession(id))?.accessToken;
    if (token == null || token.isEmpty) {
      throw StateError('Yandex Music is not authenticated.');
    }
    final response = await _http
        .post(
          Uri.parse('$baseUrl$path'),
          headers: <String, String>{
            'Authorization': 'OAuth $token',
            'X-Yandex-Music-Client': _yandexClientHeader,
            'Accept': 'application/json',
            'Accept-Language': 'ru',
          },
          body: body,
        )
        .timeout(_httpTimeout);
    if (response.statusCode == 401 || response.statusCode == 403) {
      throw _YandexAuthRejectedException(
        'Яндекс.Музыка отклонила токен (HTTP ${response.statusCode}). '
        'Переподключите аккаунт с действующим OAuth-токном (y0_...).',
      );
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw http.ClientException(
        'Yandex Music API error (${response.statusCode})',
        Uri.parse('$baseUrl$path'),
      );
    }
    final decoded = jsonDecode(
      utf8.decode(response.bodyBytes, allowMalformed: true),
    );
    if (decoded is! Map<String, dynamic>) {
      throw FormatException(
        'Yandex Music API returned non-object JSON for $path',
      );
    }
    return decoded;
  }

  static String? _cleanToken(String? raw) {
    if (raw == null) return null;
    var trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      final extracted = _extractAccessToken(Uri.tryParse(trimmed));
      if (extracted != null && extracted.isNotEmpty) {
        trimmed = extracted.trim();
      } else {
        return null;
      }
    }
    trimmed = trimmed.replaceFirst(
      RegExp(r'^(OAuth|Bearer)\s+', caseSensitive: false),
      '',
    );
    return trimmed.isEmpty ? null : trimmed;
  }

  static String? _extractAccessToken(Uri? callbackUri) {
    if (callbackUri == null) return null;
    if (callbackUri.queryParameters.containsKey('access_token')) {
      return callbackUri.queryParameters['access_token'];
    }
    if (callbackUri.fragment.isNotEmpty) {
      try {
        final fragmentParams = Uri.splitQueryString(callbackUri.fragment);
        return fragmentParams['access_token'];
      } catch (_) {
        final match = RegExp(
          r'(?:^|&)access_token=([^&]+)',
        ).firstMatch(callbackUri.fragment);
        return match?.group(1);
      }
    }
    return null;
  }

  static String? _normalizeCoverUri(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    final clean = raw.replaceAll('%%', '400x400');
    if (clean.startsWith('http://') || clean.startsWith('https://')) {
      return clean;
    }
    return 'https://$clean';
  }
}

/// Plugin `music_source:yandex` mounting [YandexMusicSource] with automatic
/// HTTP client cleanup in [EffectScope].
class YandexMusicSourcePlugin implements Plugin {
  YandexMusicSourcePlugin({http.Client? httpClient})
    : _injectedClient = httpClient;

  static const pluginId = 'music_source:yandex';
  static const serviceName = 'music_source:yandex';

  final http.Client? _injectedClient;

  @override
  String get id => pluginId;

  @override
  String get version => '0.1.0';

  @override
  Future<void> apply(AppContext ctx) async {
    final filterAds = ctx.configValue<bool>('filterAds', true)!;
    final vault =
        ctx.tryGet<TokenVault>(TokenVault.serviceName) ?? InMemoryTokenVault();
    final ownsClient = _injectedClient == null;
    final clientFactory = ctx.tryGet<http.Client Function()>(
      'system:http_client_factory',
    );
    final client = _injectedClient ?? clientFactory?.call() ?? http.Client();

    ctx.effect(() {
      if (ownsClient) {
        ctx.onDispose(client.close);
      }
      ctx.provide<MusicSource>(
        serviceName,
        YandexMusicSource(
          httpClient: client,
          tokenVault: vault,
          filterAdsEnabled: filterAds,
        ),
      );
    });
  }

  @override
  Future<void> dispose() async {}
}

class _YandexAuthRejectedException implements Exception {
  const _YandexAuthRejectedException(this.message);
  final String message;

  @override
  String toString() => message;
}
