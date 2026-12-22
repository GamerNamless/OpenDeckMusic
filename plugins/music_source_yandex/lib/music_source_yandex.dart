import 'dart:convert';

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

    final token =
        result.manualToken ?? _extractAccessToken(result.callbackUri);
    if (token == null || token.isEmpty) {
      throw StateError('Yandex Music OAuth completed without an access token.');
    }

    String? uid;
    try {
      final status = await _getJson('/account/status', tokenOverride: token);
      final account = status['result']?['account'] as Map<String, dynamic>?;
      uid = account?['uid']?.toString();
    } catch (_) {
      // Account lookup can be retried later when network is available.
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

  Track? _mapAndFilterItem(Map<String, dynamic> raw) {
    final itemType = (raw['itemType'] as String?)?.toLowerCase();
    final isWrapped = raw.containsKey('track') || itemType != null;
    final trackMap = isWrapped ? raw['track'] : raw;

    if (trackMap is! Map<String, dynamic>) {
      return null;
    }

    if (filterAdsEnabled) {
      if (itemType != null && itemType != 'track') {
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
    if (filterAdsEnabled && artistNames.isEmpty) {
      return null;
    }

    final durationMs = (trackMap['durationMs'] as num?)?.toInt();
    if (filterAdsEnabled && durationMs != null && durationMs < 15000) {
      return null;
    }

    String? albumTitle;
    String? coverUrl;
    final albumsRaw = trackMap['albums'];
    if (albumsRaw is List && albumsRaw.isNotEmpty && albumsRaw.first is Map) {
      final firstAlbum = albumsRaw.first as Map;
      albumTitle = firstAlbum['title'] as String?;
      coverUrl = _normalizeCoverUri(firstAlbum['coverUri'] as String?);
    }
    coverUrl ??= _normalizeCoverUri(trackMap['coverUri'] as String?);

    return Track(
      sourceId: trackId,
      source: id,
      title: title,
      artist: artistNames.isEmpty ? 'Unknown Artist' : artistNames.join(', '),
      album: albumTitle,
      coverUrl: coverUrl,
      durationMs: durationMs,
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
    final json = await _getJson('/rotor/station/user:onyourwave/tracks');
    final sequence = json['result']?['sequence'];
    if (sequence is! List) return;
    for (final item in sequence) {
      if (item is Map<String, dynamic>) {
        yield item;
      }
    }
  }

  @override
  Stream<Track> getLiked() async* {
    final uid = await _requireUid();
    final json = await _getJson('/users/$uid/likes/tracks');
    final trackRefs = json['result']?['library']?['tracks'];
    if (trackRefs is! List || trackRefs.isEmpty) return;

    final ids = trackRefs
        .whereType<Map<String, dynamic>>()
        .map((e) => e['id']?.toString())
        .whereType<String>()
        .take(100)
        .toList();
    if (ids.isEmpty) return;

    final details = await _postForm(
      '/tracks',
      <String, String>{'track-ids': ids.join(',')},
    );
    final list = details['result'];
    if (list is! List) return;

    for (final item in list.whereType<Map<String, dynamic>>()) {
      final track = _mapAndFilterItem(item);
      if (track != null) {
        yield track.copyWith(isLiked: true);
      }
    }
  }

  @override
  Future<List<Playlist>> getUserPlaylists() async {
    final uid = await _requireUid();
    final json = await _getJson('/users/$uid/playlists/list');
    final rawList = json['result'];
    if (rawList is! List) return const <Playlist>[];

    return rawList.whereType<Map<String, dynamic>>().map((pl) {
      return Playlist(
        id: '${pl['kind'] ?? pl['playlistUuid'] ?? ''}',
        source: id,
        name: (pl['title'] as String?) ?? 'Без названия',
        description: pl['description'] as String?,
        coverUrl: _normalizeCoverUri(pl['ogImage'] as String?),
      );
    }).toList();
  }

  @override
  Future<Playlist> getPlaylist(String playlistId) async {
    final uid = await _requireUid();
    final json = await _getJson('/users/$uid/playlists/$playlistId');
    final pl = json['result'] as Map<String, dynamic>? ?? const {};
    final rawTracks = pl['tracks'] as List? ?? const [];

    final tracks = <Track>[];
    for (final item in rawTracks.whereType<Map<String, dynamic>>()) {
      final track = _mapAndFilterItem(item);
      if (track != null) tracks.add(track);
    }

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
    final json = await _getJson('/search?text=$encoded&type=track&page=0');
    final results = json['result']?['tracks']?['results'];
    if (results is! List) return const <Track>[];

    final tracks = <Track>[];
    for (final item in results.whereType<Map<String, dynamic>>()) {
      final track = _mapAndFilterItem(item);
      if (track != null) tracks.add(track);
    }
    return tracks;
  }

  @override
  Future<Track> getTrack(String trackId) async {
    final json = await _getJson('/tracks/$trackId');
    final list = json['result'];
    if (list is List && list.isNotEmpty && list.first is Map<String, dynamic>) {
      final track = _mapAndFilterItem(list.first as Map<String, dynamic>);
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
        ..sort(
          (a, b) => ((b['bitrateInKbps'] as num?) ?? 0).compareTo(
            (a['bitrateInKbps'] as num?) ?? 0,
          ),
        );
      if (best.isEmpty) {
        return const UnavailablePlaybackSource('No playable stream variant.');
      }
      final urlStr = best.first['downloadInfoUrl'] as String?;
      if (urlStr == null || urlStr.isEmpty) {
        return const UnavailablePlaybackSource('Missing downloadInfoUrl.');
      }
      return DirectStreamSource(Uri.parse(urlStr));
    } catch (error) {
      return UnavailablePlaybackSource('Yandex playback resolution failed: $error');
    }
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
    final response = await _http.get(
      Uri.parse('$baseUrl$path'),
      headers: <String, String>{
        'Authorization': 'OAuth $token',
        'Accept': 'application/json',
      },
    );
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw http.ClientException(
        'Yandex Music API error (${response.statusCode})',
        Uri.parse('$baseUrl$path'),
      );
    }
    return jsonDecode(response.body) as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> _postForm(
    String path,
    Map<String, String> body,
  ) async {
    final token = (await _vault.readSession(id))?.accessToken;
    if (token == null || token.isEmpty) {
      throw StateError('Yandex Music is not authenticated.');
    }
    final response = await _http.post(
      Uri.parse('$baseUrl$path'),
      headers: <String, String>{
        'Authorization': 'OAuth $token',
        'Accept': 'application/json',
      },
      body: body,
    );
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw http.ClientException(
        'Yandex Music API error (${response.statusCode})',
        Uri.parse('$baseUrl$path'),
      );
    }
    return jsonDecode(response.body) as Map<String, dynamic>;
  }

  static String? _extractAccessToken(Uri? callbackUri) {
    if (callbackUri == null) return null;
    if (callbackUri.queryParameters.containsKey('access_token')) {
      return callbackUri.queryParameters['access_token'];
    }
    if (callbackUri.fragment.isNotEmpty) {
      final fragmentParams = Uri.splitQueryString(callbackUri.fragment);
      return fragmentParams['access_token'];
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
    final client = _injectedClient ?? http.Client();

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
