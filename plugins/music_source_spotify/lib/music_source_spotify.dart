import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:opendeck_kernel/kernel.dart';
import 'package:opendeck_music_source_api/music_source_api.dart';

import 'pkce.dart';

export 'pkce.dart';

/// Spotify Web API source plugin.
///
/// Respects Section 10 DRM rules: never bypasses Spotify DRM; resolves playback
/// legally to [PreviewStreamSource] or [ExternalConnectSource].
class SpotifyMusicSource implements MusicSource {
  SpotifyMusicSource({
    required http.Client httpClient,
    required TokenVault tokenVault,
    this.filterAdsEnabled = true,
    this.baseUrl = 'https://api.spotify.com/v1',
    this.accountsBaseUrl = 'https://accounts.spotify.com',
    this.clientId = placeholderClientId,
    this.defaultRedirectUri = defaultCallbackUri,
  }) : _http = httpClient,
       _vault = tokenVault;

  static const sourceKey = 'spotify';
  static const placeholderClientId = 'opendeck-music-pkce-client';
  static const defaultCallbackUri = 'http://127.0.0.1:43821/callback';
  static const clientIdVaultKey = 'spotify_client_id';
  static const publicLinksToken = '__opendeck_spotify_public_links__';
  static const Duration _httpTimeout = Duration(seconds: 15);

  bool get hasCustomClientId =>
      clientId.trim().isNotEmpty && clientId.trim() != placeholderClientId;

  final Map<String, Playlist> _publicPlaylistCache = <String, Playlist>{};
  Future<bool>? _refreshInFlight;

  final http.Client _http;
  final TokenVault _vault;
  final String baseUrl;
  final String accountsBaseUrl;
  final String clientId;
  final String defaultRedirectUri;

  @override
  final bool filterAdsEnabled;

  @override
  String get id => sourceKey;

  @override
  String get displayName => 'Spotify';

  @override
  Set<PluginCapability> get capabilities => const {
    PluginCapability.recommendations,
    PluginCapability.likes,
    PluginCapability.playlists,
    PluginCapability.search,
    PluginCapability.previewOnly,
    PluginCapability.remoteControl,
  };

  @override
  Future<bool> isAuthenticated() async {
    final session = await _vault.readSession(id);
    if (session == null || session.accessToken.isEmpty) return false;
    if (!session.isExpired) return true;
    final hasRefreshToken =
        session.refreshToken != null && session.refreshToken!.isNotEmpty;
    final hasSpDcCookie =
        session.cookies != null && session.cookies!.contains('sp_dc=');
    return hasRefreshToken || hasSpDcCookie;
  }

  @override
  Future<void> authenticate(
    AuthPresenter presenter, {
    PkcePair? pkceOverride,
  }) async {
    final pkce = pkceOverride ?? PkcePair.generate();
    final authorizeUri = Uri.parse('$accountsBaseUrl/authorize').replace(
      queryParameters: <String, String>{
        'response_type': 'code',
        'client_id': clientId,
        'redirect_uri': defaultRedirectUri,
        'code_challenge_method': PkcePair.codeChallengeMethod,
        'code_challenge': pkce.codeChallenge,
        'state': pkce.state,
        'scope':
            'user-library-read user-library-modify user-top-read user-read-recently-played playlist-read-private user-read-playback-state user-modify-playback-state',
      },
    );

    final result = await presenter.presentAuth(
      AuthRequest(
        sourceId: id,
        authorizationUrl: authorizeUri,
        redirectUriPrefix: 'http://127.0.0.1',
      ),
    );
    if (result == null) return;

    if (result.cookies != null && result.cookies!.trim().isNotEmpty) {
      final raw = result.cookies!.trim();
      // Mode A: Public Spotify playlist/album URLs (NO Premium, NO login!)
      if (raw.startsWith('public_links:')) {
        final urls = raw.substring('public_links:'.length).trim();
        final refs = _parsePublicSpotifyRefs(urls);
        if (refs.isEmpty) {
          throw StateError(
            'Не найдено ссылок на плейлисты/альбомы Spotify. '
            'Вставьте ссылку вида https://open.spotify.com/playlist/...',
          );
        }
        _publicPlaylistCache.clear();
        await _vault.saveSession(
          id,
          AuthSession(accessToken: publicLinksToken, cookies: urls),
        );
        return;
      }

      // Mode B: Free Spotify account via `sp_dc` browser cookie (NO Premium, NO Dev App!)
      final spDc = _extractSpDcCookie(raw);
      if (spDc == null || spDc.isEmpty) {
        throw StateError(
          'Не найдено значение sp_dc. Откройте open.spotify.com → F12 → Application → '
          'Cookies → скопируйте значение sp_dc и вставьте его сюда.',
        );
      }
      final exchanged = await _exchangeSpDcForToken(spDc);
      await _vault.saveSession(
        id,
        AuthSession(
          accessToken: exchanged.accessToken,
          expiresAt: exchanged.expiresAt,
          cookies: 'sp_dc=$spDc',
        ),
      );
      return;
    }

    if (result.manualToken != null && result.manualToken!.isNotEmpty) {
      final cleanToken = result.manualToken!.trim().replaceFirst(
        RegExp(r'^bearer\s+', caseSensitive: false),
        '',
      );
      await _validateManualToken(cleanToken);
      await _vault.saveSession(
        id,
        AuthSession(accessToken: cleanToken),
      );
      return;
    }

    final callbackUri = result.callbackUri;
    if (callbackUri == null) {
      throw StateError('Spotify OAuth PKCE flow returned no callback URI.');
    }
    final error = callbackUri.queryParameters['error'];
    if (error != null && error.isNotEmpty) {
      throw StateError('Spotify OAuth denied ($error).');
    }

    final returnedState = callbackUri.queryParameters['state'];
    if (returnedState != pkce.state) {
      throw StateError('Spotify OAuth PKCE state mismatch (CSRF check failed).');
    }

    final code = callbackUri.queryParameters['code'];
    if (code == null || code.isEmpty) {
      throw StateError('Spotify OAuth PKCE callback missing authorization code.');
    }

    final redirectUsed =
        result.resolvedRedirectUri ??
        Uri(
          scheme: callbackUri.scheme,
          userInfo: callbackUri.userInfo,
          host: callbackUri.host,
          port: callbackUri.hasPort ? callbackUri.port : null,
          path: callbackUri.path,
        ).toString();

    await _exchangeAuthorizationCode(
      code: code,
      codeVerifier: pkce.codeVerifier,
      redirectUri: redirectUsed,
    );
  }

  Future<void> _exchangeAuthorizationCode({
    required String code,
    required String codeVerifier,
    required String redirectUri,
  }) async {
    final tokenUri = Uri.parse('$accountsBaseUrl/api/token');
    final response = await _http
        .post(
          tokenUri,
          headers: const <String, String>{
            'Content-Type': 'application/x-www-form-urlencoded',
            'Accept': 'application/json',
          },
          body: <String, String>{
            'grant_type': 'authorization_code',
            'client_id': clientId,
            'code': code,
            'redirect_uri': redirectUri,
            'code_verifier': codeVerifier,
          },
        )
        .timeout(_httpTimeout);

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw http.ClientException(
        'Spotify PKCE token exchange failed (${response.statusCode})',
        tokenUri,
      );
    }

    final decoded = jsonDecode(
      utf8.decode(response.bodyBytes, allowMalformed: true),
    );
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Spotify token response is not a JSON object.');
    }
    final json = decoded;
    final accessToken = json['access_token'] as String?;
    if (accessToken == null || accessToken.isEmpty) {
      throw StateError('Spotify token response missing access_token.');
    }

    final expiresIn = (json['expires_in'] as num?)?.toInt();
    final expiresAt = expiresIn != null
        ? DateTime.now().toUtc().add(Duration(seconds: expiresIn))
        : null;

    await _vault.saveSession(
      id,
      AuthSession(
        accessToken: accessToken,
        refreshToken: json['refresh_token'] as String?,
        expiresAt: expiresAt,
      ),
    );
  }

  /// Refreshes an expired session using either `sp_dc` cookie (Free Web Player)
  /// or PKCE `refresh_token` without `client_secret`.
  Future<bool> refreshAccessToken() {
    final inFlight = _refreshInFlight;
    if (inFlight != null) return inFlight;
    final future = _refreshAccessTokenImpl().whenComplete(() {
      _refreshInFlight = null;
    });
    _refreshInFlight = future;
    return future;
  }

  Future<bool> _refreshAccessTokenImpl() async {
    final current = await _vault.readSession(id);
    if (current?.cookies != null && current!.cookies!.contains('sp_dc=')) {
      final spDc = _extractSpDcCookie(current.cookies!);
      if (spDc != null && spDc.isNotEmpty) {
        try {
          final exchanged = await _exchangeSpDcForToken(spDc);
          await _vault.saveSession(
            id,
            AuthSession(
              accessToken: exchanged.accessToken,
              expiresAt: exchanged.expiresAt,
              cookies: 'sp_dc=$spDc',
            ),
          );
          return true;
        } catch (_) {
          return false;
        }
      }
    }

    final refreshToken = current?.refreshToken;
    if (refreshToken == null || refreshToken.isEmpty) {
      return false;
    }

    try {
      final tokenUri = Uri.parse('$accountsBaseUrl/api/token');
      final response = await _http
          .post(
            tokenUri,
            headers: const <String, String>{
              'Content-Type': 'application/x-www-form-urlencoded',
              'Accept': 'application/json',
            },
            body: <String, String>{
              'grant_type': 'refresh_token',
              'client_id': clientId,
              'refresh_token': refreshToken,
            },
          )
          .timeout(_httpTimeout);

      if (response.statusCode < 200 || response.statusCode >= 300) {
        return false;
      }

      final decoded = jsonDecode(
        utf8.decode(response.bodyBytes, allowMalformed: true),
      );
      if (decoded is! Map<String, dynamic>) return false;
      final accessToken = decoded['access_token'] as String?;
      if (accessToken == null || accessToken.isEmpty) {
        return false;
      }
      final expiresIn = (decoded['expires_in'] as num?)?.toInt();

      await _vault.saveSession(
        id,
        AuthSession(
          accessToken: accessToken,
          refreshToken: (decoded['refresh_token'] as String?) ?? refreshToken,
          expiresAt: expiresIn != null
              ? DateTime.now().toUtc().add(Duration(seconds: expiresIn))
              : null,
          accountId: current?.accountId,
        ),
      );
      return true;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> logout() => _vault.deleteSession(id);

  @override
  Stream<Track> getRecommendations() async* {
    final session = await _vault.readSession(id);
    if (session?.accessToken == publicLinksToken) {
      final pls = await _loadPublicPlaylists(session?.cookies ?? '');
      for (final pl in pls) {
        for (final t in pl.tracks) {
          yield t;
        }
      }
      return;
    }
    yield* _filterAds(_fetchRawRecommendations());
  }

  /// Exposes [_filterAds] for direct unit tests against Spotify Web API JSON.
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
    final trackMap = raw['track'] is Map<String, dynamic>
        ? raw['track'] as Map<String, dynamic>
        : raw;

    if (filterAdsEnabled) {
      final type = (trackMap['type'] as String?)?.toLowerCase();
      if (type != 'track') {
        return null;
      }
      if (trackMap['is_playable'] == false) {
        return null;
      }
      final restrictions = trackMap['restrictions'];
      if (restrictions is Map && restrictions['reason'] != null) {
        return null;
      }
      if (trackMap['is_local'] == true) {
        return null;
      }
    }

    final trackId = (trackMap['id'] as String?)?.trim() ?? '';
    final title = (trackMap['name'] as String?)?.trim() ?? '';
    if (trackId.isEmpty || title.isEmpty) {
      return null;
    }

    final artistsRaw = trackMap['artists'];
    final artists = <String>[];
    if (artistsRaw is List) {
      for (final a in artistsRaw) {
        if (a is Map && a['name'] is String) {
          final name = (a['name'] as String).trim();
          if (name.isNotEmpty) artists.add(name);
        }
      }
    }
    if (filterAdsEnabled && artists.isEmpty) {
      return null;
    }

    final albumMap = trackMap['album'] as Map<String, dynamic>?;
    final albumName = albumMap?['name'] as String?;
    String? coverUrl;
    final images = albumMap?['images'];
    if (images is List && images.isNotEmpty && images.first is Map) {
      coverUrl = (images.first as Map)['url'] as String?;
    }

    final previewUrlStr = trackMap['preview_url'] as String?;
    final playbackSource =
        previewUrlStr != null && previewUrlStr.isNotEmpty
            ? PreviewStreamSource(Uri.parse(previewUrlStr))
            : ExternalConnectSource('spotify:track:$trackId');

    final tags = <String>{};
    int? year;
    final releaseDate = albumMap?['release_date'] as String?;
    if (releaseDate != null && releaseDate.length >= 4) {
      year = int.tryParse(releaseDate.substring(0, 4));
    }
    final albumType = (albumMap?['album_type'] as String?)?.trim().toLowerCase();
    if (albumType != null && albumType.isNotEmpty && albumType != 'album') {
      tags.add(albumType);
    }
    final popularity = (trackMap['popularity'] as num?)?.toInt();
    if (popularity != null && popularity >= 75) {
      tags.add('хит');
    }
    final genresRaw = albumMap?['genres'] ?? trackMap['genres'];
    if (genresRaw is List) {
      for (final g in genresRaw.whereType<String>()) {
        final clean = g.trim().toLowerCase();
        if (clean.isNotEmpty) tags.add(clean);
      }
    }
    final label = (albumMap?['label'] as String?)?.trim();
    final explicit = trackMap['explicit'] == true;

    return Track(
      sourceId: trackId,
      source: id,
      title: title,
      artist: artists.isEmpty ? 'Unknown Artist' : artists.join(', '),
      album: albumName,
      coverUrl: coverUrl,
      durationMs: (trackMap['duration_ms'] as num?)?.toInt(),
      tags: List<String>.unmodifiable(tags),
      year: year,
      explicit: explicit,
      label: label?.isNotEmpty == true ? label : null,
      playbackSource: playbackSource,
    );
  }

  Future<void> _validateManualToken(String token) async {
    final uri = Uri.parse('$baseUrl/me');
    try {
      final response = await _http
          .get(
            uri,
            headers: <String, String>{
              'Authorization': 'Bearer $token',
              'Accept': 'application/json',
            },
          )
          .timeout(_httpTimeout);
      if (response.statusCode == 401 || response.statusCode == 403) {
        throw StateError(
          'Токен Spotify отклонён сервером (HTTP ${response.statusCode}). '
          'Проверьте срок действия токена или выполните вход через PKCE.',
        );
      }
    } on StateError {
      rethrow;
    } catch (_) {
      // Offline / unit-test HTTP override does not block saving.
    }
  }

  Stream<Map<String, dynamic>> _fetchRawRecommendations() async* {
    // Spotify deprecated /v1/recommendations for newer apps; cascade across
    // Top Tracks -> Recently Played -> Saved Library -> Recommendations (with seeds).
    final seenIds = <String>{};

    Future<List<Map<String, dynamic>>> tryEndpoint(
      String path,
      String listKey,
    ) async {
      try {
        final json = await _getJson(path);
        final raw = json[listKey];
        if (raw is List) {
          return raw.whereType<Map<String, dynamic>>().toList();
        }
      } catch (_) {
        // Cascade to next endpoint.
      }
      return const <Map<String, dynamic>>[];
    }

    for (final step in const <(String, String)>[
      ('/me/top/tracks?limit=50&time_range=short_term', 'items'),
      ('/me/top/tracks?limit=50&time_range=medium_term', 'items'),
      ('/me/player/recently-played?limit=50', 'items'),
      ('/me/tracks?limit=50&market=from_token', 'items'),
    ]) {
      final batch = await tryEndpoint(step.$1, step.$2);
      for (final item in batch) {
        final inner = item['track'] is Map<String, dynamic>
            ? item['track'] as Map<String, dynamic>
            : item;
        final trackId = inner['id']?.toString();
        if (trackId != null && trackId.isNotEmpty && !seenIds.add(trackId)) {
          continue;
        }
        yield item;
      }
    }

    if (seenIds.isEmpty) {
      final json = await _getJson(
        '/recommendations?limit=50&market=from_token&seed_genres=pop,rock,electronic',
      );
      final tracks = json['tracks'];
      if (tracks is List) {
        for (final item in tracks.whereType<Map<String, dynamic>>()) {
          yield item;
        }
      }
    }
  }

  @override
  Stream<Track> getLiked() async* {
    final session = await _vault.readSession(id);
    if (session?.accessToken == publicLinksToken) {
      return;
    }
    Uri? nextUri = Uri.parse('$baseUrl/me/tracks?limit=50&market=from_token');
    final visited = <String>{};

    while (nextUri != null && visited.add(nextUri.toString())) {
      final json = await _getJsonUri(nextUri);
      final items = json['items'];
      if (items is! List || items.isEmpty) break;
      await for (final track in _filterAds(
        Stream.fromIterable(items.whereType<Map<String, dynamic>>()),
      )) {
        yield track.copyWith(isLiked: true);
      }
      final nextStr = json['next'] as String?;
      nextUri = (nextStr != null && nextStr.isNotEmpty)
          ? Uri.tryParse(nextStr)
          : null;
    }
  }

  @override
  Future<List<Playlist>> getUserPlaylists() async {
    final session = await _vault.readSession(id);
    if (session?.accessToken == publicLinksToken) {
      return _loadPublicPlaylists(session?.cookies ?? '');
    }
    final playlists = <Playlist>[];
    Uri? nextUri = Uri.parse('$baseUrl/me/playlists?limit=50');
    final visited = <String>{};

    while (nextUri != null && visited.add(nextUri.toString())) {
      final json = await _getJsonUri(nextUri);
      final items = json['items'];
      if (items is! List || items.isEmpty) break;
      for (final pl in items.whereType<Map<String, dynamic>>()) {
        String? cover;
        final images = pl['images'];
        if (images is List && images.isNotEmpty && images.first is Map) {
          cover = (images.first as Map)['url'] as String?;
        }
        final total = (pl['tracks']?['total'] as num?)?.toInt();
        final desc = (pl['description'] as String?)?.trim();
        playlists.add(
          Playlist(
            id: (pl['id'] as String?) ?? '',
            source: id,
            name: (pl['name'] as String?) ?? 'Spotify Playlist',
            description: (desc != null && desc.isNotEmpty)
                ? desc
                : (total != null ? '$total треков' : null),
            coverUrl: cover,
          ),
        );
      }
      final nextStr = json['next'] as String?;
      nextUri = (nextStr != null && nextStr.isNotEmpty)
          ? Uri.tryParse(nextStr)
          : null;
    }
    return playlists;
  }

  @override
  Future<Playlist> getPlaylist(String playlistId) async {
    final session = await _vault.readSession(id);
    if (session?.accessToken == publicLinksToken) {
      final cached = _publicPlaylistCache[playlistId];
      if (cached != null) return cached;
      final loaded = await _fetchPublicEmbedPlaylist(
        type: playlistId.startsWith('album:') ? 'album' : 'playlist',
        entityId: playlistId.replaceFirst(RegExp(r'^(album|playlist):'), ''),
      );
      if (loaded != null) {
        _publicPlaylistCache[loaded.id] = loaded;
        return loaded;
      }
      throw StateError('Публичный плейлист Spotify "$playlistId" недоступен.');
    }
    final json = await _getJson('/playlists/$playlistId?market=from_token');
    final tracksObj = json['tracks'] as Map<String, dynamic>?;
    final firstItems = tracksObj?['items'] as List? ?? const [];
    final allTracks = await _filterAds(
      Stream.fromIterable(firstItems.whereType<Map<String, dynamic>>()),
    ).toList();

    var nextStr = tracksObj?['next'] as String?;
    final visited = <String>{};
    while (nextStr != null && nextStr.isNotEmpty && visited.add(nextStr)) {
      final nextUri = Uri.tryParse(nextStr);
      if (nextUri == null) break;
      final page = await _getJsonUri(nextUri);
      final pageItems = page['items'] as List? ?? const [];
      if (pageItems.isEmpty) break;
      allTracks.addAll(
        await _filterAds(
          Stream.fromIterable(pageItems.whereType<Map<String, dynamic>>()),
        ).toList(),
      );
      nextStr = page['next'] as String?;
    }

    return Playlist(
      id: playlistId,
      source: id,
      name: (json['name'] as String?) ?? 'Spotify Playlist',
      description: json['description'] as String?,
      tracks: allTracks,
    );
  }

  @override
  Future<List<Track>> search(String query) async {
    if (query.trim().isEmpty) return const <Track>[];
    final session = await _vault.readSession(id);
    if (session?.accessToken == publicLinksToken) {
      final q = query.trim().toLowerCase();
      final pls = await _loadPublicPlaylists(session?.cookies ?? '');
      return [
        for (final pl in pls)
          for (final t in pl.tracks)
            if (t.title.toLowerCase().contains(q) ||
                t.artist.toLowerCase().contains(q))
              t,
      ];
    }
    final encoded = Uri.encodeQueryComponent(query.trim());
    final all = <Track>[];
    final seen = <String>{};

    for (final offset in const [0, 50]) {
      final json = await _getJson(
        '/search?q=$encoded&type=track&limit=50&offset=$offset&market=from_token',
      );
      final items = json['tracks']?['items'] as List? ?? const [];
      if (items.isEmpty) break;
      final page = await _filterAds(
        Stream.fromIterable(items.whereType<Map<String, dynamic>>()),
      ).toList();
      for (final t in page) {
        if (seen.add(t.sourceId)) all.add(t);
      }
      final next = json['tracks']?['next'] as String?;
      if (next == null || next.isEmpty) break;
    }
    return all;
  }

  @override
  Future<Track> getTrack(String trackId) async {
    final session = await _vault.readSession(id);
    if (session?.accessToken == publicLinksToken) {
      for (final pl in _publicPlaylistCache.values) {
        for (final t in pl.tracks) {
          if (t.sourceId == trackId) return t;
        }
      }
      throw StateError(
        'Spotify track "$trackId" is unavailable in public links mode.',
      );
    }
    final json = await _getJson('/tracks/$trackId?market=from_token');
    final track = _mapAndFilterItem(json);
    if (track == null) {
      throw StateError('Spotify track "$trackId" is unavailable or filtered.');
    }
    return track;
  }

  @override
  Future<void> toggleLike(String trackId, {required bool liked}) async {
    await _toggleLikeInternal(trackId, liked: liked, allowRefresh: true);
  }

  Future<void> _toggleLikeInternal(
    String trackId, {
    required bool liked,
    required bool allowRefresh,
  }) async {
    var session = await _vault.readSession(id);
    if (session == null || session.accessToken.isEmpty) {
      throw StateError('Spotify is not authenticated.');
    }
    if (session.accessToken == publicLinksToken) {
      throw StateError(
        'Лайки Spotify недоступны в режиме публичных ссылок без авторизации.',
      );
    }
    if (session.isExpired && allowRefresh) {
      final refreshed = await refreshAccessToken();
      if (refreshed) {
        session = await _vault.readSession(id);
      }
    }
    final token = session?.accessToken;
    if (token == null || token.isEmpty) {
      throw StateError('Spotify is not authenticated.');
    }
    final uri = Uri.parse('$baseUrl/me/tracks?ids=$trackId');
    final headers = <String, String>{
      'Authorization': 'Bearer $token',
      'Accept': 'application/json',
    };
    final response = liked
        ? await _http.put(uri, headers: headers).timeout(_httpTimeout)
        : await _http.delete(uri, headers: headers).timeout(_httpTimeout);
    if (response.statusCode == 401 && allowRefresh) {
      final refreshed = await refreshAccessToken();
      if (refreshed) {
        return _toggleLikeInternal(trackId, liked: liked, allowRefresh: false);
      }
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw http.ClientException(
        'Spotify API error (${response.statusCode})',
        uri,
      );
    }
  }

  @override
  Future<PlaybackSource> resolvePlayback(String trackId) async {
    final session = await _vault.readSession(id);
    if (session?.accessToken == publicLinksToken) {
      for (final pl in _publicPlaylistCache.values) {
        for (final t in pl.tracks) {
          if (t.sourceId == trackId && t.playbackSource != null) {
            return t.playbackSource!;
          }
        }
      }
      return ExternalConnectSource('spotify:track:$trackId');
    }
    try {
      final track = await getTrack(trackId);
      return track.playbackSource ?? ExternalConnectSource('spotify:track:$trackId');
    } catch (_) {
      return ExternalConnectSource('spotify:track:$trackId');
    }
  }

  static String? _extractSpDcCookie(String raw) {
    final trimmed = raw.trim().replaceFirst(
      RegExp(r'^cookie\s*:\s*', caseSensitive: false),
      '',
    );
    final m = RegExp(r'(?:^|;\s*)sp_dc=([^;\s]+)').firstMatch(trimmed);
    if (m != null) return m.group(1)?.trim();
    final looksLikeCookiePair = RegExp(r'^[A-Za-z0-9_-]{1,32}=').hasMatch(
      trimmed,
    );
    if (!looksLikeCookiePair &&
        !trimmed.contains(';') &&
        !trimmed.contains(' ') &&
        trimmed.length > 20) {
      return trimmed;
    }
    return null;
  }

  Future<({String accessToken, DateTime? expiresAt})> _exchangeSpDcForToken(
    String spDc,
  ) async {
    final uri = Uri.parse(
      'https://open.spotify.com/get_access_token?reason=transport&productType=web_player',
    );
    final res = await _http
        .get(
          uri,
          headers: <String, String>{
            'Cookie': 'sp_dc=$spDc',
            'Accept': 'application/json',
            'User-Agent':
                'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
                '(KHTML, like Gecko) Chrome/134.0.0.0 Safari/537.36',
          },
        )
        .timeout(_httpTimeout);
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw StateError(
        'Spotify отклонил sp_dc cookie (HTTP ${res.statusCode}). '
        'Попробуйте режим «Публичные ссылки» — он работает вообще без входа и Premium!',
      );
    }
    final decoded = jsonDecode(utf8.decode(res.bodyBytes, allowMalformed: true));
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Spotify web token response is not a JSON object.');
    }
    final json = decoded;
    final token = (json['accessToken'] as String?)?.trim() ?? '';
    if (token.isEmpty || json['isAnonymous'] == true) {
      throw StateError(
        'Cookie sp_dc устарел или принадлежит анонимной сессии. '
        'Войдите в open.spotify.com и скопируйте свежий sp_dc, либо используйте режим «Публичные ссылки».',
      );
    }
    final expMs = (json['accessTokenExpirationTimestampMs'] as num?)?.toInt();
    return (
      accessToken: token,
      expiresAt: expMs != null
          ? DateTime.fromMillisecondsSinceEpoch(expMs, isUtc: true)
          : null,
    );
  }

  static List<({String type, String id})> _parsePublicSpotifyRefs(String raw) {
    final out = <({String type, String id})>[];
    final seen = <String>{};
    final re = RegExp(
      r'(?:open\.spotify\.com/(?:intl-[a-z]+/)?|spotify:)(playlist|album)[/:]([A-Za-z0-9]{10,32})',
      caseSensitive: false,
    );
    for (final m in re.allMatches(raw)) {
      final type = m.group(1)!.toLowerCase();
      final eid = m.group(2)!;
      final key = '$type:$eid';
      if (seen.add(key)) out.add((type: type, id: eid));
    }
    return out;
  }

  Future<List<Playlist>> _loadPublicPlaylists(String rawUrls) async {
    final refs = _parsePublicSpotifyRefs(rawUrls);
    final result = <Playlist>[];
    for (final r in refs) {
      final key = '${r.type}:${r.id}';
      final cached = _publicPlaylistCache[key];
      if (cached != null) {
        result.add(cached);
        continue;
      }
      final fetched = await _fetchPublicEmbedPlaylist(
        type: r.type,
        entityId: r.id,
      );
      if (fetched != null) {
        _publicPlaylistCache[key] = fetched;
        result.add(fetched);
      }
    }
    return result;
  }

  Future<Playlist?> _fetchPublicEmbedPlaylist({
    required String type,
    required String entityId,
  }) async {
    try {
      final uri = Uri.parse('https://open.spotify.com/embed/$type/$entityId');
      final res = await _http
          .get(
            uri,
            headers: const <String, String>{
              'Accept': 'text/html,application/xhtml+xml',
              'User-Agent':
                  'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
                  '(KHTML, like Gecko) Chrome/134.0.0.0 Safari/537.36',
            },
          )
          .timeout(_httpTimeout);
      if (res.statusCode < 200 || res.statusCode >= 300) return null;
      final html = utf8.decode(res.bodyBytes, allowMalformed: true);
      final match = RegExp(
        r'<script[^>]+id="__NEXT_DATA__"[^>]*>(.*?)</script>',
        dotAll: true,
      ).firstMatch(html);
      if (match == null) return null;

      final root = jsonDecode(match.group(1)!) as Map<String, dynamic>;
      final entity =
          root['props']?['pageProps']?['state']?['data']?['entity']
              as Map<String, dynamic>?;
      if (entity == null) return null;

      final name = (entity['name'] as String?)?.trim() ?? 'Spotify $entityId';
      String? cover;
      final visualSources = entity['visualIdentity']?['image'] as List? ??
          entity['coverArt']?['sources'] as List? ??
          const [];
      if (visualSources.isNotEmpty && visualSources.first is Map) {
        cover = (visualSources.first as Map)['url'] as String?;
      }

      final trackList = entity['trackList'] as List? ?? const [];
      final tracks = <Track>[];
      for (final item in trackList.whereType<Map<String, dynamic>>()) {
        final uriStr = (item['uri'] as String?) ?? '';
        if (filterAdsEnabled &&
            uriStr.isNotEmpty &&
            !uriStr.startsWith('spotify:track:')) {
          continue;
        }
        final tid = uriStr.contains(':')
            ? uriStr.split(':').last
            : ((item['uid'] as String?) ?? '');
        final title = (item['title'] as String?)?.trim() ?? '';
        final artist = (item['subtitle'] as String?)?.trim() ?? 'Spotify Artist';
        if (tid.isEmpty || title.isEmpty) continue;
        final previewUrl = item['audioPreview']?['url'] as String?;
        final previewUri =
            (previewUrl != null && previewUrl.isNotEmpty)
                ? Uri.tryParse(previewUrl)
                : null;
        final durationMs = (item['duration'] as num?)?.toInt();
        tracks.add(
          Track(
            sourceId: tid,
            source: id,
            title: title,
            artist: artist,
            album: type == 'album' ? name : null,
            coverUrl: cover,
            durationMs: durationMs,
            explicit: item['isExplicit'] == true,
            playbackSource: previewUri != null
                ? PreviewStreamSource(previewUri)
                : ExternalConnectSource('spotify:track:$tid'),
          ),
        );
      }

      return Playlist(
        id: '$type:$entityId',
        source: id,
        name: name,
        description: '${tracks.length} треков • Без Premium',
        coverUrl: cover,
        tracks: tracks,
      );
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, dynamic>> _getJson(
    String path, {
    bool allowRefresh = true,
  }) => _getJsonUri(Uri.parse('$baseUrl$path'), allowRefresh: allowRefresh);

  Future<Map<String, dynamic>> _getJsonUri(
    Uri uri, {
    bool allowRefresh = true,
  }) async {
    var session = await _vault.readSession(id);
    if (session == null || session.accessToken.isEmpty) {
      throw StateError('Spotify is not authenticated.');
    }
    if (session.isExpired && allowRefresh) {
      final refreshed = await refreshAccessToken();
      if (refreshed) {
        session = await _vault.readSession(id);
      }
    }
    final token = session?.accessToken;
    if (token == null || token.isEmpty) {
      throw StateError('Spotify is not authenticated.');
    }
    final response = await _http
        .get(
          uri,
          headers: <String, String>{
            'Authorization': 'Bearer $token',
            'Accept': 'application/json',
          },
        )
        .timeout(_httpTimeout);
    if (response.statusCode == 401 && allowRefresh) {
      final refreshed = await refreshAccessToken();
      if (refreshed) {
        return _getJsonUri(uri, allowRefresh: false);
      }
    }
    if (response.statusCode == 401 || response.statusCode == 403) {
      throw http.ClientException(
        'Spotify отклонил токен (HTTP ${response.statusCode}). '
        'Переподключите Spotify в настройках.',
        uri,
      );
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw http.ClientException(
        'Spotify API error (${response.statusCode})',
        uri,
      );
    }
    final decoded = jsonDecode(
      utf8.decode(response.bodyBytes, allowMalformed: true),
    );
    if (decoded is! Map<String, dynamic>) {
      throw FormatException('Spotify API returned non-object JSON for $uri');
    }
    return decoded;
  }
}

/// Plugin `music_source:spotify` mounting [SpotifyMusicSource].
class SpotifyMusicSourcePlugin implements Plugin {
  SpotifyMusicSourcePlugin({http.Client? httpClient})
    : _injectedClient = httpClient;

  static const pluginId = 'music_source:spotify';
  static const serviceName = 'music_source:spotify';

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
    var clientId = ctx.configValue<String>(
      'clientId',
      SpotifyMusicSource.placeholderClientId,
    )!;
    if (clientId == SpotifyMusicSource.placeholderClientId) {
      final savedClient = await vault.readSession(
        SpotifyMusicSource.clientIdVaultKey,
      );
      if (savedClient != null && savedClient.accessToken.trim().isNotEmpty) {
        clientId = savedClient.accessToken.trim();
      }
    }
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
        SpotifyMusicSource(
          httpClient: client,
          tokenVault: vault,
          filterAdsEnabled: filterAds,
          clientId: clientId,
        ),
      );
    });
  }

  @override
  Future<void> dispose() async {}
}
