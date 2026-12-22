import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:opendeck_kernel/kernel.dart';
import 'package:opendeck_music_source_api/music_source_api.dart';

/// YouTube Music InnerTube source plugin with built-in heuristic [_filterAds].
class YouTubeMusicSource implements MusicSource {
  YouTubeMusicSource({
    required http.Client httpClient,
    required TokenVault tokenVault,
    this.filterAdsEnabled = true,
    this.baseUrl = 'https://music.youtube.com/youtubei/v1',
  }) : _http = httpClient,
       _vault = tokenVault;

  static const sourceKey = 'youtube';

  static final RegExp _adTitlePattern = RegExp(
    r'(реклама|промо|\bsponsored\b|\bad\s*:|\bpromo\b|\badvertisement\b)',
    caseSensitive: false,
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

    final cookies = result.cookies;
    final token = result.manualToken ?? '';
    if ((cookies == null || cookies.isEmpty) && token.isEmpty) {
      throw StateError('YouTube Music auth returned neither cookies nor token.');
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

  Stream<Track> _filterAds(Stream<Map<String, dynamic>> raw) async* {
    await for (final item in raw) {
      final track = _mapAndFilterItem(item);
      if (track != null) {
        yield track;
      }
    }
  }

  Track? _mapAndFilterItem(Map<String, dynamic> raw) {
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

      if (_adTitlePattern.hasMatch(title)) {
        return null;
      }

      if (durationSeconds != null && durationSeconds < 30) {
        return null;
      }

      if (artist.isEmpty || album == null || album.isEmpty) {
        return null;
      }

      if (!_hasAllowedAudioPlayback(raw)) {
        return null;
      }
    }

    final coverUrl = _extractThumbnail(raw);
    return Track(
      sourceId: videoId,
      source: id,
      title: title,
      artist: artist.isEmpty ? 'Unknown Artist' : artist,
      album: album,
      coverUrl: coverUrl,
      durationMs: durationSeconds != null ? durationSeconds * 1000 : null,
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
    final json = await _postInnerTube('/next', <String, dynamic>{
      'playlistId': 'RDAMVM',
      'isAudioOnly': true,
    });
    final items = json['tracks'];
    if (items is List) {
      for (final item in items.whereType<Map<String, dynamic>>()) {
        yield item;
      }
    }
  }

  @override
  Stream<Track> getLiked() async* {
    final json = await _postInnerTube('/browse', <String, dynamic>{
      'browseId': 'FEmusic_liked_videos',
    });
    final items = json['tracks'];
    if (items is List) {
      await for (final track in _filterAds(
        Stream.fromIterable(items.whereType<Map<String, dynamic>>()),
      )) {
        yield track.copyWith(isLiked: true);
      }
    }
  }

  @override
  Future<List<Playlist>> getUserPlaylists() async {
    final json = await _postInnerTube('/browse', <String, dynamic>{
      'browseId': 'FEmusic_liked_playlists',
    });
    final raw = json['playlists'];
    if (raw is! List) return const <Playlist>[];
    return raw.whereType<Map<String, dynamic>>().map((pl) {
      return Playlist(
        id: (pl['playlistId'] as String?) ?? '',
        source: id,
        name: (pl['title'] as String?) ?? 'YouTube Mix',
        coverUrl: _extractThumbnail(pl),
      );
    }).toList();
  }

  @override
  Future<Playlist> getPlaylist(String playlistId) async {
    final json = await _postInnerTube('/browse', <String, dynamic>{
      'browseId': playlistId.startsWith('VL') ? playlistId : 'VL$playlistId',
    });
    final rawTracks = json['tracks'] as List? ?? const [];
    final tracks = await _filterAds(
      Stream.fromIterable(rawTracks.whereType<Map<String, dynamic>>()),
    ).toList();
    return Playlist(
      id: playlistId,
      source: id,
      name: (json['title'] as String?) ?? 'Плейлист YouTube Music',
      tracks: tracks,
    );
  }

  @override
  Future<List<Track>> search(String query) async {
    if (query.trim().isEmpty) return const <Track>[];
    final json = await _postInnerTube('/search', <String, dynamic>{
      'query': query.trim(),
      'params': 'EgWKAQIIAWoKEAkQBRAKEAMQBA%3D%3D',
    });
    final raw = json['tracks'] as List? ?? const [];
    return _filterAds(
      Stream.fromIterable(raw.whereType<Map<String, dynamic>>()),
    ).toList();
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
      final formats =
          json['streamingData']?['adaptiveFormats'] as List? ?? const [];
      final audioFormats = formats
          .whereType<Map<String, dynamic>>()
          .where(
            (f) =>
                (f['mimeType'] as String? ?? '').startsWith('audio/') &&
                f['url'] is String,
          )
          .toList()
        ..sort(
          (a, b) =>
              ((b['bitrate'] as num?) ?? 0).compareTo((a['bitrate'] as num?) ?? 0),
        );
      if (audioFormats.isEmpty) {
        return const UnavailablePlaybackSource('No direct audio stream URL.');
      }
      return DirectStreamSource(Uri.parse(audioFormats.first['url'] as String));
    } catch (error) {
      return UnavailablePlaybackSource(
        'YouTube Music playback resolution failed: $error',
      );
    }
  }

  Future<Map<String, dynamic>> _postInnerTube(
    String path,
    Map<String, dynamic> payload,
  ) async {
    final session = await _vault.readSession(id);
    if (session == null) {
      throw StateError('YouTube Music is not authenticated.');
    }
    final headers = <String, String>{
      'Content-Type': 'application/json',
      'Accept': 'application/json',
      'X-YouTube-Client-Name': '67',
      'X-YouTube-Client-Version': '1.20260101.01.00',
      if (session.cookies != null && session.cookies!.isNotEmpty)
        'Cookie': session.cookies!,
      if (session.accessToken.isNotEmpty)
        'Authorization': 'Bearer ${session.accessToken}',
    };

    final body = <String, dynamic>{
      'context': const <String, dynamic>{
        'client': <String, dynamic>{
          'clientName': 'WEB_REMIX',
          'clientVersion': '1.20260101.01.00',
        },
      },
      ...payload,
    };

    final uri = Uri.parse('$baseUrl$path');
    final response = await _http.post(
      uri,
      headers: headers,
      body: jsonEncode(body),
    );
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw http.ClientException(
        'YouTube Music API error (${response.statusCode})',
        uri,
      );
    }
    return jsonDecode(response.body) as Map<String, dynamic>;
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
