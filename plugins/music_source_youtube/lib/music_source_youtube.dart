import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:opendeck_kernel/kernel.dart';
import 'package:opendeck_music_source_api/music_source_api.dart';

/// YouTube Music InnerTube source plugin with real `SAPISIDHASH` authentication,
/// recursive InnerTube renderer parsing, and built-in heuristic [_filterAds].
class YouTubeMusicSource implements MusicSource {
  YouTubeMusicSource({
    required http.Client httpClient,
    required TokenVault tokenVault,
    this.filterAdsEnabled = true,
    this.baseUrl = 'https://music.youtube.com/youtubei/v1',
  }) : _http = httpClient,
       _vault = tokenVault;

  static const sourceKey = 'youtube';
  static const _origin = 'https://music.youtube.com';
  static const _webRemixVersion = '1.20250310.01.00';
  static const Duration _httpTimeout = Duration(seconds: 15);
  static const int _maxContinuationPages = 20;

  static final RegExp _adTitlePattern = RegExp(
    r'(?:^|[^\p{L}\p{N}_])(реклама|промо|sponsored|promo|advertisement)(?:$|[^\p{L}\p{N}_])|\bad\s*:',
    caseSensitive: false,
    unicode: true,
  );

  static const Set<String> _blockedVideoTypes = <String>{
    'PODCAST_EPISODE',
    'MUSIC_VIDEO_TYPE_PODCAST_EPISODE',
    'UGC',
    'MUSIC_VIDEO_TYPE_UGC',
    'AD',
    'PROMO',
    'SPONSORED',
  };

  final http.Client _http;
  final TokenVault _vault;
  final String baseUrl;

  @override
  final bool filterAdsEnabled;

  @override
  String get id => sourceKey;

  @override
  String get displayName => 'YouTube Music';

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
        ((session.cookies != null && session.cookies!.isNotEmpty) ||
            session.accessToken.isNotEmpty) &&
        !session.isExpired;
  }

  @override
  Future<void> authenticate(AuthPresenter presenter) async {
    final result = await presenter.presentAuth(
      AuthRequest(
        sourceId: id,
        authorizationUrl: Uri.parse('https://music.youtube.com/'),
        redirectUriPrefix: 'https://music.youtube.com/',
        captureCookies: true,
      ),
    );
    if (result == null) return;

    var cookies = result.cookies?.trim();
    var token = (result.manualToken ?? '').trim();

    // Strip accidental "Cookie:" or "Bearer " header prefixes.
    if (cookies != null && cookies.isNotEmpty) {
      cookies = cookies.replaceFirst(
        RegExp(r'^cookie\s*:\s*', caseSensitive: false),
        '',
      );
      if (cookies.startsWith('http://') || cookies.startsWith('https://')) {
        throw StateError(
          'Вставлен URL вместо Cookie. Откройте music.youtube.com → F12 (DevTools) → '
          'Network → любой запрос browse → скопируйте заголовок Cookie (содержит SAPISID=...).',
        );
      }
      if (!cookies.contains('=') && cookies.length > 20) {
        // User pasted a raw Bearer OAuth token into the field.
        token = cookies.replaceFirst(
          RegExp(r'^bearer\s+', caseSensitive: false),
          '',
        );
        cookies = null;
      }
    }
    if (token.isNotEmpty) {
      token = token.replaceFirst(
        RegExp(r'^bearer\s+', caseSensitive: false),
        '',
      );
    }

    if ((cookies == null || cookies.isEmpty) && token.isEmpty) {
      throw StateError(
        'YouTube Music: вставьте строку Cookie (с SAPISID=...) или OAuth-токен.',
      );
    }

    await _vault.saveSession(
      id,
      AuthSession(accessToken: token, cookies: cookies),
    );
  }

  @override
  Future<void> logout() => _vault.deleteSession(id);

  @override
  Stream<Track> getRecommendations() {
    return _filterAds(_fetchRawWatchMix());
  }

  /// Exposes [_filterAds] for direct unit tests against InnerTube/ytmusic payloads.
  Stream<Track> filterRawRecommendations(Stream<Map<String, dynamic>> raw) =>
      _filterAds(raw);

  Stream<Track> _filterAds(
    Stream<Map<String, dynamic>> raw, {
    bool requireAlbum = true,
    bool applyAdTitleFilter = true,
  }) async* {
    await for (final item in raw) {
      final track = _mapAndFilterItem(
        item,
        requireAlbum: requireAlbum,
        applyAdTitleFilter: applyAdTitleFilter,
      );
      if (track != null) {
        yield track;
      }
    }
  }

  Track? _mapAndFilterItem(
    Map<String, dynamic> raw, {
    bool requireAlbum = true,
    bool applyAdTitleFilter = true,
  }) {
    final videoId = (raw['videoId'] as String?)?.trim() ?? '';
    final title = (raw['title'] as String?)?.trim() ?? '';
    if (videoId.isEmpty || title.isEmpty) {
      return null;
    }

    final artist = _extractArtist(raw);
    final album = _extractAlbum(raw);
    final durationSeconds = _extractDurationSeconds(raw);

    if (filterAdsEnabled) {
      if (raw['isAd'] == true ||
          raw['advertisement'] == true ||
          raw['sponsored'] == true) {
        return null;
      }

      final videoType = (raw['videoType'] as String?)?.toUpperCase();
      if (videoType != null) {
        if (_blockedVideoTypes.contains(videoType)) {
          return null;
        }
        if (videoType != 'MUSIC_VIDEO_TYPE_ATV' &&
            videoType != 'MUSIC_VIDEO_TYPE_OMV') {
          return null;
        }
      }

      if (applyAdTitleFilter && _adTitlePattern.hasMatch(title)) {
        return null;
      }

      if (durationSeconds != null && durationSeconds < 30) {
        return null;
      }

      if (artist.isEmpty || (requireAlbum && (album == null || album.isEmpty))) {
        return null;
      }

      if (!_hasAllowedAudioPlayback(raw)) {
        return null;
      }
    }

    final coverUrl = _extractThumbnail(raw);
    final tags = <String>{};
    int? year;
    final rawYear = raw['year'];
    if (rawYear is num) {
      year = rawYear.toInt();
    } else if (rawYear is String) {
      year = int.tryParse(rawYear.trim());
    }
    if (year == null && album != null) {
      final ym = RegExp(r'\b(19|20)\d{2}\b').firstMatch(album);
      if (ym != null) year = int.tryParse(ym.group(0)!);
    }
    final rawTags = raw['tags'] ?? raw['genres'];
    if (rawTags is List) {
      for (final t in rawTags.whereType<String>()) {
        final clean = t.trim().toLowerCase();
        if (clean.isNotEmpty) tags.add(clean);
      }
    }
    final vType = (raw['videoType'] as String?)?.toUpperCase();
    if (vType == 'MUSIC_VIDEO_TYPE_OMV') tags.add('клип');
    final explicit =
        raw['isExplicit'] == true ||
        raw['explicit'] == true ||
        (raw['badges'] is List &&
            (raw['badges'] as List).toString().contains('EXPLICIT'));

    return Track(
      sourceId: videoId,
      source: id,
      title: title,
      artist: artist.isEmpty ? 'Unknown Artist' : artist,
      album: album,
      coverUrl: coverUrl,
      durationMs: durationSeconds != null ? durationSeconds * 1000 : null,
      tags: List<String>.unmodifiable(tags),
      year: year,
      explicit: explicit,
    );
  }

  /// Checks `get_song` playability rules from Section 4.3 when present on item.
  static bool _hasAllowedAudioPlayback(Map<String, dynamic> raw) {
    final playability = raw['playabilityStatus'];
    if (playability is Map<String, dynamic>) {
      final status = playability['status'] as String?;
      if (status != null && status != 'OK') {
        return false;
      }
      final audioOnly =
          playability['audioOnlyPlayability']?['audioOnlyPlayabilityRenderer']
              ?['audioOnlyAvailability'] ??
          raw['audioOnlyAvailability'];
      if (audioOnly is String && audioOnly != 'FEATURE_AVAILABILITY_ALLOWED') {
        return false;
      }
    } else if (raw.containsKey('audioOnlyAvailability')) {
      final audioOnly = raw['audioOnlyAvailability'] as String?;
      if (audioOnly != 'FEATURE_AVAILABILITY_ALLOWED') {
        return false;
      }
    }

    if (raw.containsKey('streamingData')) {
      final streaming = raw['streamingData'];
      if (streaming is! Map || streaming.isEmpty) {
        return false;
      }
    }
    return true;
  }

  static String _extractArtist(Map<String, dynamic> raw) {
    final direct = raw['artist'];
    if (direct is String && direct.trim().isNotEmpty) {
      return direct.trim();
    }
    final list = raw['artists'];
    if (list is List) {
      final names = list
          .map((e) => e is Map ? (e['name'] as String?) : e?.toString())
          .whereType<String>()
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty)
          .toList();
      if (names.isNotEmpty) return names.join(', ');
    }
    return '';
  }

  static String? _extractAlbum(Map<String, dynamic> raw) {
    final album = raw['album'];
    if (album is String && album.trim().isNotEmpty) {
      return album.trim();
    }
    if (album is Map && album['name'] is String) {
      final name = (album['name'] as String).trim();
      return name.isEmpty ? null : name;
    }
    return null;
  }

  static int? _extractDurationSeconds(Map<String, dynamic> raw) {
    final direct = raw['durationSeconds'] ?? raw['duration_seconds'];
    if (direct is num) return direct.toInt();
    final ms = raw['durationMs'];
    if (ms is num) return (ms / 1000).round();
    final text = raw['duration'] as String?;
    if (text != null && text.contains(':')) {
      final parts = text.split(':').map(int.tryParse).toList();
      if (parts.every((p) => p != null)) {
        if (parts.length == 2) return parts[0]! * 60 + parts[1]!;
        if (parts.length == 3) {
          return parts[0]! * 3600 + parts[1]! * 60 + parts[2]!;
        }
      }
    }
    return null;
  }

  static String? _extractThumbnail(Map<String, dynamic> raw) {
    if (raw['coverUrl'] is String) return raw['coverUrl'] as String;
    final thumbs = raw['thumbnails'];
    if (thumbs is List && thumbs.isNotEmpty && thumbs.last is Map) {
      return (thumbs.last as Map)['url'] as String?;
    }
    return null;
  }

  Stream<Map<String, dynamic>> _fetchRawWatchMix() async* {
    // 1. Real YouTube Music Home feed with continuation pages (no 1-page cap).
    var yieldedAny = false;
    final seenVideoIds = <String>{};
    try {
      final seenTokens = <String>{};
      var homeJson = await _postInnerTube('/browse', <String, dynamic>{
        'browseId': 'FEmusic_home',
      });
      for (var page = 0; page < _maxContinuationPages; page++) {
        final homeItems = _extractInnerTubeTracks(homeJson);
        for (final item in homeItems) {
          final vid = item['videoId']?.toString();
          if (vid == null || seenVideoIds.add(vid)) {
            yieldedAny = true;
            yield item;
          }
        }
        final cont = _extractContinuationToken(homeJson);
        if (cont == null || !seenTokens.add(cont)) break;
        homeJson = await _postInnerTube('/browse', <String, dynamic>{
          'continuation': cont,
        });
      }
      if (yieldedAny) return;
    } catch (_) {
      // Fall through to /next (used by mocks & alternate sessions).
    }

    // 2. Watch mix (/next) — primary mock path & mix endpoint.
    try {
      final nextJson = await _postInnerTube('/next', <String, dynamic>{
        'playlistId': 'RDAMVM',
        'isAudioOnly': true,
      });
      final nextItems = _extractInnerTubeTracks(nextJson);
      for (final item in nextItems) {
        yieldedAny = true;
        yield item;
      }
      if (yieldedAny) return;
    } catch (error) {
      if (!yieldedAny) {
        // Try Charts fallback before propagating error.
        try {
          final chartsJson = await _postInnerTube('/browse', <String, dynamic>{
            'browseId': 'FEmusic_charts',
          });
          final chartItems = _extractInnerTubeTracks(chartsJson);
          if (chartItems.isNotEmpty) {
            for (final item in chartItems) {
              yield item;
            }
            return;
          }
        } catch (_) {
          rethrow;
        }
        rethrow;
      }
    }
  }

  @override
  Stream<Track> getLiked() async* {
    final seenIds = <String>{};
    final seenTokens = <String>{};
    var json = await _postInnerTube('/browse', <String, dynamic>{
      'browseId': 'FEmusic_liked_videos',
    });

    for (var page = 0; page < _maxContinuationPages; page++) {
      final items = _extractInnerTubeTracks(json);
      await for (final track in _filterAds(
        Stream.fromIterable(items),
        requireAlbum: false,
        applyAdTitleFilter: false,
      )) {
        if (seenIds.add(track.sourceId)) {
          yield track.copyWith(isLiked: true);
        }
      }
      final continuation = _extractContinuationToken(json);
      if (continuation == null || !seenTokens.add(continuation)) break;
      json = await _postInnerTube('/browse', <String, dynamic>{
        'continuation': continuation,
      });
    }
  }

  @override
  Future<List<Playlist>> getUserPlaylists() async {
    final playlists = <Playlist>[];
    final seenIds = <String>{};

    // Query both Liked Playlists AND Library Landing (where YouTube Music places
    // user-created playlists on newer InnerTube accounts).
    for (final browseId in const [
      'FEmusic_liked_playlists',
      'FEmusic_library_landing',
    ]) {
      try {
        final seenTokens = <String>{};
        var json = await _postInnerTube('/browse', <String, dynamic>{
          'browseId': browseId,
        });

        for (var page = 0; page < _maxContinuationPages; page++) {
          for (final pl in _extractInnerTubePlaylists(json)) {
            final normKey = pl.id.replaceFirst(RegExp(r'^VL'), '');
            if (normKey.isNotEmpty &&
                normKey != 'SE' &&
                seenIds.add(normKey)) {
              playlists.add(pl);
            }
          }
          final continuation = _extractContinuationToken(json);
          if (continuation == null || !seenTokens.add(continuation)) break;
          json = await _postInnerTube('/browse', <String, dynamic>{
            'continuation': continuation,
          });
        }
      } catch (_) {
        if (browseId == 'FEmusic_liked_playlists' && playlists.isEmpty) {
          // Continue to FEmusic_library_landing fallback before giving up.
          continue;
        }
      }
    }
    return playlists;
  }

  @override
  Future<Playlist> getPlaylist(String playlistId) async {
    final browseId = (playlistId.startsWith('VL') ||
            playlistId.startsWith('MPREb_') ||
            playlistId.startsWith('FEmusic_'))
        ? playlistId
        : 'VL$playlistId';
    var json = await _postInnerTube('/browse', <String, dynamic>{
      'browseId': browseId,
    });
    final headerTitle =
        (json['title'] as String?) ??
        _extractFirstText(json['header']) ??
        'Плейлист YouTube Music';

    final allTracks = <Track>[];
    final seenIds = <String>{};
    final seenTokens = <String>{};

    for (var pageIdx = 0; pageIdx < _maxContinuationPages; pageIdx++) {
      final rawTracks = _extractInnerTubeTracks(json);
      final page = await _filterAds(
        Stream.fromIterable(rawTracks),
        requireAlbum: false,
        applyAdTitleFilter: false,
      ).toList();
      for (final t in page) {
        if (seenIds.add(t.sourceId)) allTracks.add(t);
      }
      final continuation = _extractContinuationToken(json);
      if (continuation == null || !seenTokens.add(continuation)) break;
      json = await _postInnerTube('/browse', <String, dynamic>{
        'continuation': continuation,
      });
    }

    return Playlist(
      id: playlistId,
      source: id,
      name: headerTitle,
      tracks: allTracks,
    );
  }

  static String? _extractContinuationToken(dynamic node) {
    if (node is Map) {
      final nextCont = node['nextContinuationData'];
      if (nextCont is Map && nextCont['continuation'] is String) {
        final token = (nextCont['continuation'] as String).trim();
        if (token.isNotEmpty) return token;
      }
      final cmd = node['continuationCommand'];
      if (cmd is Map && cmd['token'] is String) {
        final token = (cmd['token'] as String).trim();
        if (token.isNotEmpty) return token;
      }
      for (final value in node.values) {
        final found = _extractContinuationToken(value);
        if (found != null) return found;
      }
    } else if (node is List) {
      for (final item in node) {
        final found = _extractContinuationToken(item);
        if (found != null) return found;
      }
    }
    return null;
  }

  @override
  Future<List<Track>> search(String query) async {
    if (query.trim().isEmpty) return const <Track>[];
    final all = <Track>[];
    final seenIds = <String>{};
    final seenTokens = <String>{};
    var json = await _postInnerTube('/search', <String, dynamic>{
      'query': query.trim(),
      'params': 'EgWKAQIIAWoKEAkQBRAKEAMQBA%3D%3D',
    });

    for (var page = 0; page < 3; page++) {
      final raw = _extractInnerTubeTracks(json);
      final parsed = await _filterAds(Stream.fromIterable(raw)).toList();
      for (final t in parsed) {
        if (seenIds.add(t.sourceId)) all.add(t);
      }
      final cont = _extractContinuationToken(json);
      if (cont == null || !seenTokens.add(cont)) break;
      json = await _postInnerTube('/search', <String, dynamic>{
        'continuation': cont,
      });
    }
    return all;
  }

  @override
  Future<Track> getTrack(String videoId) async {
    final json = await _postInnerTube('/player', <String, dynamic>{
      'videoId': videoId,
    });
    final details = json['videoDetails'] as Map<String, dynamic>?;
    if (details != null) {
      return Track(
        sourceId: videoId,
        source: id,
        title: (details['title'] as String?) ?? videoId,
        artist: (details['author'] as String?) ?? 'Unknown Artist',
        durationMs: int.tryParse('${details['lengthSeconds'] ?? ''}') != null
            ? int.parse('${details['lengthSeconds']}') * 1000
            : null,
      );
    }
    throw StateError('YouTube Music track "$videoId" not found.');
  }

  @override
  Future<void> toggleLike(String videoId, {required bool liked}) async {
    final endpoint = liked ? '/like/like' : '/like/removelike';
    await _postInnerTube(endpoint, <String, dynamic>{
      'target': <String, dynamic>{'videoId': videoId},
    });
  }

  @override
  Future<PlaybackSource> resolvePlayback(String videoId) async {
    try {
      final json = await _postInnerTube('/player', <String, dynamic>{
        'videoId': videoId,
      });
      if (!_hasAllowedAudioPlayback(json)) {
        return const UnavailablePlaybackSource(
          'Audio-only playback is not allowed for this item.',
        );
      }
      final direct = _pickBestAudioFormatUrl(json);
      if (direct != null) {
        return DirectStreamSource(Uri.parse(direct));
      }

      // Real WEB_REMIX often returns signatureCipher instead of direct `url`;
      // retry with IOS InnerTube client which exposes direct audio stream URLs.
      final iosJson = await _postInnerTube(
        '/player',
        <String, dynamic>{'videoId': videoId},
        clientOverride: const <String, dynamic>{
          'clientName': 'IOS',
          'clientVersion': '19.45.4',
          'deviceModel': 'iPhone16,2',
          'hl': 'ru',
          'gl': 'RU',
        },
        clientNameHeader: '5',
        clientVersionHeader: '19.45.4',
      );
      if (!_hasAllowedAudioPlayback(iosJson)) {
        return const UnavailablePlaybackSource(
          'Audio-only playback is not allowed for this item.',
        );
      }
      final iosUrl = _pickBestAudioFormatUrl(iosJson);
      if (iosUrl == null) {
        return const UnavailablePlaybackSource('No direct audio stream URL.');
      }
      return DirectStreamSource(Uri.parse(iosUrl));
    } catch (error) {
      return UnavailablePlaybackSource(
        'YouTube Music playback resolution failed: $error',
      );
    }
  }

  static String? _pickBestAudioFormatUrl(Map<String, dynamic> json) {
    final formats =
        json['streamingData']?['adaptiveFormats'] as List? ?? const [];
    final audioFormats = formats
        .whereType<Map<String, dynamic>>()
        .where(
          (f) =>
              (f['mimeType'] as String? ?? '').startsWith('audio/') &&
              f['url'] is String &&
              (f['url'] as String).isNotEmpty,
        )
        .toList()
      ..sort(
        (a, b) =>
            ((b['bitrate'] as num?) ?? 0).compareTo((a['bitrate'] as num?) ?? 0),
      );
    if (audioFormats.isEmpty) return null;
    return audioFormats.first['url'] as String;
  }

  /// Extracts normalized track maps from either simplified mock payloads
  /// (`json['tracks']`) or real YouTube Music InnerTube renderer trees.
  static List<Map<String, dynamic>> extractInnerTubeTracks(
    Map<String, dynamic> root,
  ) => _extractInnerTubeTracks(root);

  static List<Map<String, dynamic>> _extractInnerTubeTracks(
    Map<String, dynamic> root,
  ) {
    final direct = root['tracks'];
    if (direct is List) {
      return direct.whereType<Map<String, dynamic>>().toList();
    }

    final results = <Map<String, dynamic>>[];
    final seenVideoIds = <String>{};

    void walk(dynamic node) {
      if (node is List) {
        for (final item in node) {
          walk(item);
        }
        return;
      }
      if (node is! Map) return;

      final responsive = node['musicResponsiveListItemRenderer'];
      if (responsive is Map<String, dynamic>) {
        final parsed = _parseResponsiveListItem(responsive);
        if (parsed != null && seenVideoIds.add(parsed['videoId'] as String)) {
          results.add(parsed);
        }
        return;
      }

      final panel = node['playlistPanelVideoRenderer'];
      if (panel is Map<String, dynamic>) {
        final parsed = _parsePanelVideoItem(panel);
        if (parsed != null && seenVideoIds.add(parsed['videoId'] as String)) {
          results.add(parsed);
        }
        return;
      }

      final twoRow = node['musicTwoRowItemRenderer'];
      if (twoRow is Map<String, dynamic>) {
        final parsed = _parseTwoRowTrackItem(twoRow);
        if (parsed != null && seenVideoIds.add(parsed['videoId'] as String)) {
          results.add(parsed);
        }
        return;
      }

      for (final value in node.values) {
        walk(value);
      }
    }

    walk(root);
    return results;
  }

  static Map<String, dynamic>? _parseResponsiveListItem(
    Map<String, dynamic> item,
  ) {
    final watchEndpoint = _findWatchEndpoint(item);
    final videoId =
        (item['playlistItemData']?['videoId'] as String?) ??
        (watchEndpoint?['videoId'] as String?);
    if (videoId == null || videoId.isEmpty) return null;

    final flexCols = item['flexColumns'] as List? ?? const [];
    final title = _extractFlexColumnText(flexCols, 0);
    if (title == null || title.isEmpty) return null;

    final metaRuns = <Map<String, dynamic>>[];
    for (var i = 1; i < flexCols.length; i++) {
      metaRuns.addAll(_extractFlexColumnRuns(flexCols, i));
    }
    final fixedCols = item['fixedColumns'] as List? ?? const [];
    for (var i = 0; i < fixedCols.length; i++) {
      final renderer = fixedCols[i] is Map
          ? (fixedCols[i] as Map)['musicResponsiveListItemFixedColumnRenderer']
          : null;
      final textMap = renderer is Map ? renderer['text'] : null;
      final runs = textMap is Map ? textMap['runs'] : null;
      if (runs is List) {
        metaRuns.addAll(runs.whereType<Map<String, dynamic>>());
      }
    }

    final meta = _parseMetadataRuns(metaRuns);
    final videoType =
        watchEndpoint?['watchEndpointMusicSupportedConfigs']
            ?['watchEndpointMusicConfig']?['musicVideoType']
        as String?;
    final thumbnails =
        item['thumbnail']?['musicThumbnailRenderer']?['thumbnail']?['thumbnails'];

    return <String, dynamic>{
      'videoId': videoId,
      'title': title,
      'videoType': videoType ?? 'MUSIC_VIDEO_TYPE_ATV',
      'artists': meta.artists.map((name) => {'name': name}).toList(),
      'album': {'name': meta.album ?? 'Single'},
      if (meta.duration != null) 'duration': meta.duration,
      if (thumbnails is List) 'thumbnails': thumbnails,
    };
  }

  static Map<String, dynamic>? _parsePanelVideoItem(Map<String, dynamic> item) {
    final videoId = item['videoId'] as String?;
    final title = _joinRuns(item['title']?['runs']);
    if (videoId == null || videoId.isEmpty || title.isEmpty) return null;

    final bylineRuns =
        (item['longBylineText']?['runs'] as List? ??
                item['shortBylineText']?['runs'] as List? ??
                const [])
            .whereType<Map<String, dynamic>>()
            .toList();
    final meta = _parseMetadataRuns(bylineRuns);
    final duration = _joinRuns(item['lengthText']?['runs']);
    final watchEndpoint = _findWatchEndpoint(item);
    final videoType =
        watchEndpoint?['watchEndpointMusicSupportedConfigs']
            ?['watchEndpointMusicConfig']?['musicVideoType']
        as String?;
    final thumbnails = item['thumbnail']?['thumbnails'];

    return <String, dynamic>{
      'videoId': videoId,
      'title': title,
      'videoType': videoType ?? 'MUSIC_VIDEO_TYPE_ATV',
      'artists': meta.artists.map((name) => {'name': name}).toList(),
      'album': {'name': meta.album ?? 'Single'},
      if (duration.isNotEmpty) 'duration': duration,
      if (thumbnails is List) 'thumbnails': thumbnails,
    };
  }

  static Map<String, dynamic>? _parseTwoRowTrackItem(
    Map<String, dynamic> item,
  ) {
    final watchEndpoint = item['navigationEndpoint']?['watchEndpoint'];
    if (watchEndpoint is! Map<String, dynamic>) return null;
    final videoId = watchEndpoint['videoId'] as String?;
    final title = _joinRuns(item['title']?['runs']);
    if (videoId == null || videoId.isEmpty || title.isEmpty) return null;

    final subRuns = (item['subtitle']?['runs'] as List? ?? const [])
        .whereType<Map<String, dynamic>>()
        .toList();
    final meta = _parseMetadataRuns(subRuns);
    final videoType =
        watchEndpoint['watchEndpointMusicSupportedConfigs']
            ?['watchEndpointMusicConfig']?['musicVideoType']
        as String?;
    final thumbnails =
        item['thumbnailRenderer']?['musicThumbnailRenderer']?['thumbnail']
            ?['thumbnails'];

    return <String, dynamic>{
      'videoId': videoId,
      'title': title,
      'videoType': videoType ?? 'MUSIC_VIDEO_TYPE_ATV',
      'artists': meta.artists.map((name) => {'name': name}).toList(),
      'album': {'name': meta.album ?? 'Single'},
      if (meta.duration != null) 'duration': meta.duration,
      if (thumbnails is List) 'thumbnails': thumbnails,
    };
  }

  List<Playlist> _extractInnerTubePlaylists(Map<String, dynamic> root) {
    final raw = root['playlists'];
    if (raw is List) {
      return raw.whereType<Map<String, dynamic>>().map((pl) {
        return Playlist(
          id: (pl['playlistId'] as String?) ?? '',
          source: id,
          name: (pl['title'] as String?) ?? 'YouTube Mix',
          coverUrl: _extractThumbnail(pl),
        );
      }).toList();
    }

    final playlists = <Playlist>[];
    final seenIds = <String>{};

    bool isPlaylistBrowseId(String? bid) {
      if (bid == null || bid.isEmpty) return false;
      return bid.startsWith('VL') ||
          bid.startsWith('PL') ||
          bid.startsWith('RDCLAK') ||
          bid.startsWith('OLAK') ||
          bid.startsWith('MPREb_') ||
          bid == 'LM';
    }

    String? findPlaylistId(Map<String, dynamic> m) {
      final direct =
          m['navigationEndpoint']?['browseEndpoint']?['browseId'] as String?;
      if (isPlaylistBrowseId(direct)) return direct;
      final wp = _findWatchPlaylistId(m);
      if (wp != null && wp.isNotEmpty) {
        return wp.startsWith('VL') ? wp : 'VL$wp';
      }
      return null;
    }

    void addIfValid(String? pid, String title, String? cover, String? desc) {
      if (pid == null || pid.isEmpty || title.isEmpty) return;
      final lower = title.toLowerCase();
      if (lower == 'новый плейлист' || lower == 'new playlist') return;
      final norm = pid.replaceFirst(RegExp(r'^VL'), '');
      if (norm == 'SE' || !seenIds.add(norm)) return;
      playlists.add(
        Playlist(
          id: pid,
          source: id,
          name: title,
          description: desc?.isNotEmpty == true ? desc : null,
          coverUrl: cover,
        ),
      );
    }

    String? pickThumb(dynamic thumbs) {
      if (thumbs is List && thumbs.isNotEmpty && thumbs.last is Map) {
        return (thumbs.last as Map)['url'] as String?;
      }
      return null;
    }

    void walk(dynamic node) {
      if (node is List) {
        for (final item in node) {
          walk(item);
        }
        return;
      }
      if (node is! Map) return;

      final twoRow = node['musicTwoRowItemRenderer'];
      if (twoRow is Map<String, dynamic>) {
        final pid = findPlaylistId(twoRow);
        final title = _joinRuns(twoRow['title']?['runs']);
        final subtitle = _joinRuns(twoRow['subtitle']?['runs']);
        final cover = pickThumb(
          twoRow['thumbnailRenderer']?['musicThumbnailRenderer']?['thumbnail']
              ?['thumbnails'],
        );
        addIfValid(pid, title, cover, subtitle);
        return;
      }

      final resp = node['musicResponsiveListItemRenderer'];
      if (resp is Map<String, dynamic>) {
        final pid = findPlaylistId(resp);
        if (pid != null) {
          final flexCols = resp['flexColumns'] as List? ?? const [];
          final title = _extractFlexColumnText(flexCols, 0) ?? '';
          final subtitle = _extractFlexColumnText(flexCols, 1);
          final cover = pickThumb(
            resp['thumbnail']?['musicThumbnailRenderer']?['thumbnail']
                ?['thumbnails'],
          );
          addIfValid(pid, title, cover, subtitle);
          return;
        }
      }

      final gridPl = node['gridPlaylistRenderer'];
      if (gridPl is Map<String, dynamic>) {
        final pid = gridPl['playlistId'] as String?;
        final title = _joinRuns(gridPl['title']?['runs']);
        final cover = pickThumb(gridPl['thumbnail']?['thumbnails']);
        addIfValid(pid, title, cover, null);
        return;
      }

      for (final value in node.values) {
        walk(value);
      }
    }

    walk(root);
    return playlists;
  }

  static String? _findWatchPlaylistId(dynamic node) {
    if (node is Map) {
      final wpe = node['watchPlaylistEndpoint'];
      if (wpe is Map && wpe['playlistId'] is String) {
        final pid = (wpe['playlistId'] as String).trim();
        if (pid.isNotEmpty) return pid;
      }
      for (final v in node.values) {
        final found = _findWatchPlaylistId(v);
        if (found != null) return found;
      }
    } else if (node is List) {
      for (final item in node) {
        final found = _findWatchPlaylistId(item);
        if (found != null) return found;
      }
    }
    return null;
  }

  static Map<String, dynamic>? _findWatchEndpoint(Map<String, dynamic> node) {
    if (node['watchEndpoint'] is Map<String, dynamic>) {
      return node['watchEndpoint'] as Map<String, dynamic>;
    }
    for (final value in node.values) {
      if (value is Map<String, dynamic>) {
        final found = _findWatchEndpoint(value);
        if (found != null) return found;
      } else if (value is List) {
        for (final item in value) {
          if (item is Map<String, dynamic>) {
            final found = _findWatchEndpoint(item);
            if (found != null) return found;
          }
        }
      }
    }
    return null;
  }

  static String? _extractFlexColumnText(List<dynamic> flexCols, int index) {
    final runs = _extractFlexColumnRuns(flexCols, index);
    if (runs.isEmpty) return null;
    return _joinRuns(runs);
  }

  static List<Map<String, dynamic>> _extractFlexColumnRuns(
    List<dynamic> flexCols,
    int index,
  ) {
    if (index < 0 || index >= flexCols.length) return const [];
    final col = flexCols[index];
    if (col is! Map) return const [];
    final renderer = col['musicResponsiveListItemFlexColumnRenderer'];
    if (renderer is! Map) return const [];
    final runs = renderer['text']?['runs'];
    if (runs is! List) return const [];
    return runs.whereType<Map<String, dynamic>>().toList();
  }

  static ({List<String> artists, String? album, String? duration})
  _parseMetadataRuns(List<Map<String, dynamic>> runs) {
    final artists = <String>[];
    String? album;
    String? duration;
    final durationRe = RegExp(r'^\d{1,2}:\d{2}(:\d{2})?$');
    final viewsRe = RegExp(
      r'(views|plays|просмотр|прослушив|song|трек|video|видео)',
      caseSensitive: false,
    );

    for (final run in runs) {
      final text = (run['text'] as String?)?.trim() ?? '';
      if (text.isEmpty || text == '•' || text == ',' || text == '&') continue;
      if (durationRe.hasMatch(text)) {
        duration = text;
        continue;
      }
      if (viewsRe.hasMatch(text)) continue;

      final browseId =
          run['navigationEndpoint']?['browseEndpoint']?['browseId'] as String?;
      if (browseId != null && browseId.startsWith('MPREb_')) {
        album ??= text;
      } else if (browseId != null && browseId.startsWith('UC')) {
        artists.add(text);
      } else if (artists.isEmpty) {
        artists.add(text);
      } else {
        album ??= text;
      }
    }

    return (artists: artists, album: album, duration: duration);
  }

  static String _joinRuns(dynamic runs) {
    if (runs is! List) return '';
    return runs
        .whereType<Map>()
        .map((r) => (r['text'] as String?) ?? '')
        .join()
        .trim();
  }

  static String? _extractFirstText(dynamic node) {
    if (node is Map) {
      if (node['title'] is Map && node['title']['runs'] is List) {
        final t = _joinRuns(node['title']['runs']);
        if (t.isNotEmpty) return t;
      }
      for (final value in node.values) {
        final found = _extractFirstText(value);
        if (found != null && found.isNotEmpty) return found;
      }
    } else if (node is List) {
      for (final item in node) {
        final found = _extractFirstText(item);
        if (found != null && found.isNotEmpty) return found;
      }
    }
    return null;
  }

  /// Computes Google's `SAPISIDHASH` header from a YouTube Music `Cookie` string.
  static String? buildSapisidHash(String cookies, {int? timestampSeconds}) {
    String? extract(String name) => RegExp(
      '(?:^|;\\s*)$name=([^;\\s]+)',
    ).firstMatch(cookies)?.group(1)?.trim();

    final sapisid =
        extract('SAPISID') ??
        extract('__Secure-3PAPISID') ??
        extract('__Secure-1PAPISID');
    if (sapisid == null || sapisid.isEmpty) return null;

    final ts = timestampSeconds ?? (DateTime.now().millisecondsSinceEpoch ~/ 1000);
    final digest = sha1.convert(utf8.encode('$ts $sapisid $_origin')).toString();
    return 'SAPISIDHASH ${ts}_$digest';
  }

  Future<Map<String, dynamic>> _postInnerTube(
    String path,
    Map<String, dynamic> payload, {
    Map<String, dynamic>? clientOverride,
    String clientNameHeader = '67',
    String clientVersionHeader = _webRemixVersion,
  }) async {
    final session = await _vault.readSession(id);
    if (session == null) {
      throw StateError('YouTube Music is not authenticated.');
    }

    final cookies = session.cookies;
    final sapisidAuth = cookies != null && cookies.isNotEmpty
        ? buildSapisidHash(cookies)
        : null;

    final headers = <String, String>{
      'Content-Type': 'application/json',
      'Accept': 'application/json',
      'Origin': _origin,
      'Referer': '$_origin/',
      'X-Origin': _origin,
      'X-Goog-AuthUser': '0',
      'X-YouTube-Client-Name': clientNameHeader,
      'X-YouTube-Client-Version': clientVersionHeader,
      'User-Agent':
          'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
          '(KHTML, like Gecko) Chrome/134.0.0.0 Safari/537.36',
      if (cookies != null && cookies.isNotEmpty) 'Cookie': cookies,
      if (sapisidAuth != null)
        'Authorization': sapisidAuth
      else if (session.accessToken.isNotEmpty)
        'Authorization': 'Bearer ${session.accessToken}',
    };

    final body = <String, dynamic>{
      'context': <String, dynamic>{
        'client':
            clientOverride ??
            const <String, dynamic>{
              'clientName': 'WEB_REMIX',
              'clientVersion': _webRemixVersion,
              'hl': 'ru',
              'gl': 'RU',
            },
      },
      ...payload,
    };

    final uri = Uri.parse('$baseUrl$path?prettyPrint=false');
    final response = await _http
        .post(uri, headers: headers, body: jsonEncode(body))
        .timeout(_httpTimeout);
    if (response.statusCode == 401 || response.statusCode == 403) {
      throw http.ClientException(
        'YouTube Music отклонил авторизацию (HTTP ${response.statusCode}). '
        'Обновите Cookie с SAPISID из music.youtube.com.',
        uri,
      );
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw http.ClientException(
        'YouTube Music API error (${response.statusCode})',
        uri,
      );
    }
    final decoded = jsonDecode(
      utf8.decode(response.bodyBytes, allowMalformed: true),
    );
    if (decoded is! Map<String, dynamic>) {
      throw FormatException('YouTube Music API returned non-object JSON for $path');
    }
    return decoded;
  }
}

/// Plugin `music_source:youtube_music` mounting [YouTubeMusicSource].
class YouTubeMusicSourcePlugin implements Plugin {
  YouTubeMusicSourcePlugin({http.Client? httpClient})
    : _injectedClient = httpClient;

  static const pluginId = 'music_source:youtube_music';
  static const serviceName = 'music_source:youtube_music';

  final http.Client? _injectedClient;

  @override
  String get id => pluginId;

  @override
  String get version => '0.2.0';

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
        YouTubeMusicSource(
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
