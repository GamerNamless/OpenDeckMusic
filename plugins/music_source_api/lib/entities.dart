/// Capabilities declared by a [MusicSource] plugin.
enum PluginCapability {
  recommendations,
  likes,
  playlists,
  search,
  directStream,
  previewOnly,
  remoteControl,
  localFiles,
}

/// Typed playback resolution result respecting service ToS & DRM constraints.
///
/// Spotify Web API does not expose full raw audio URLs; instead it yields
/// [PreviewStreamSource] or [ExternalConnectSource], while Yandex / YouTube /
/// Local yield [DirectStreamSource] or [LocalFileSource].
sealed class PlaybackSource {
  const PlaybackSource();
}

final class DirectStreamSource extends PlaybackSource {
  const DirectStreamSource(this.url, {this.headers = const <String, String>{}});

  final Uri url;
  final Map<String, String> headers;
}

final class LocalFileSource extends PlaybackSource {
  const LocalFileSource(this.filePath);

  final String filePath;
}

final class PreviewStreamSource extends PlaybackSource {
  const PreviewStreamSource(this.previewUrl);

  final Uri previewUrl;
}

final class ExternalConnectSource extends PlaybackSource {
  const ExternalConnectSource(this.externalUri, {this.deviceId});

  final String externalUri;
  final String? deviceId;
}

final class UnavailablePlaybackSource extends PlaybackSource {
  const UnavailablePlaybackSource(this.reason);

  final String reason;
}

class Artist {
  const Artist({
    required this.id,
    required this.source,
    required this.name,
    this.imageUrl,
  });

  final String id;
  final String source;
  final String name;
  final String? imageUrl;
}

class Album {
  const Album({
    required this.id,
    required this.source,
    required this.title,
    required this.artist,
    this.coverUrl,
    this.year,
  });

  final String id;
  final String source;
  final String title;
  final String artist;
  final String? coverUrl;
  final int? year;
}

class Track {
  const Track({
    required this.sourceId,
    required this.source,
    required this.title,
    required this.artist,
    this.album,
    this.coverUrl,
    this.durationMs,
    this.localPath,
    this.bpm,
    this.isLiked = false,
    this.tags = const <String>[],
    this.year,
    this.explicit = false,
    this.label,
    this.bitrateKbps,
    this.playbackSource,
  });

  final String sourceId;
  final String source;
  final String title;
  final String artist;
  final String? album;
  final String? coverUrl;
  final int? durationMs;
  final String? localPath;
  final double? bpm;
  final bool isLiked;
  final List<String> tags;
  final int? year;
  final bool explicit;
  final String? label;
  final int? bitrateKbps;
  final PlaybackSource? playbackSource;

  /// Canonical cross-source composite key (`<source>:<sourceId>`).
  String get key => '$source:$sourceId';

  /// Effective normalized tags combining explicit metadata tags with smart
  /// auto-tags derived from BPM, release decade, explicit flag, and offline cache.
  List<String> get effectiveTags {
    final result = <String>{};
    for (final raw in tags) {
      final clean = raw.trim().toLowerCase();
      if (clean.isNotEmpty) result.add(clean);
    }
    if (bpm != null && bpm! > 0) {
      if (bpm! < 95) {
        result.add('чилл');
      } else if (bpm! <= 128) {
        result.add('ритм');
      } else {
        result.add('драйв');
      }
    }
    if (year != null && year! >= 1950 && year! <= 2100) {
      result.add('${(year! ~/ 10) * 10}е');
    }
    if (explicit) result.add('explicit');
    if (localPath != null && localPath!.isNotEmpty) result.add('оффлайн');
    return List<String>.unmodifiable(result);
  }

  Track copyWith({
    String? sourceId,
    String? source,
    String? title,
    String? artist,
    String? album,
    String? coverUrl,
    int? durationMs,
    String? localPath,
    double? bpm,
    bool? isLiked,
    List<String>? tags,
    int? year,
    bool? explicit,
    String? label,
    int? bitrateKbps,
    PlaybackSource? playbackSource,
    bool clearLocalPath = false,
    bool clearPlaybackSource = false,
  }) {
    return Track(
      sourceId: sourceId ?? this.sourceId,
      source: source ?? this.source,
      title: title ?? this.title,
      artist: artist ?? this.artist,
      album: album ?? this.album,
      coverUrl: coverUrl ?? this.coverUrl,
      durationMs: durationMs ?? this.durationMs,
      localPath: clearLocalPath ? null : (localPath ?? this.localPath),
      bpm: bpm ?? this.bpm,
      isLiked: isLiked ?? this.isLiked,
      tags: tags ?? this.tags,
      year: year ?? this.year,
      explicit: explicit ?? this.explicit,
      label: label ?? this.label,
      bitrateKbps: bitrateKbps ?? this.bitrateKbps,
      playbackSource: clearPlaybackSource
          ? null
          : (playbackSource ?? this.playbackSource),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'sourceId': sourceId,
    'source': source,
    'title': title,
    'artist': artist,
    'album': album,
    'coverUrl': coverUrl,
    'durationMs': durationMs,
    'localPath': localPath,
    'bpm': bpm,
    'isLiked': isLiked,
    'tags': tags,
    if (year != null) 'year': year,
    if (explicit) 'explicit': explicit,
    if (label != null) 'label': label,
    if (bitrateKbps != null) 'bitrateKbps': bitrateKbps,
  };

  factory Track.fromJson(Map<String, dynamic> json) => Track(
    sourceId: json['sourceId'] as String,
    source: json['source'] as String,
    title: json['title'] as String,
    artist: json['artist'] as String,
    album: json['album'] as String?,
    coverUrl: json['coverUrl'] as String?,
    durationMs: (json['durationMs'] as num?)?.toInt(),
    localPath: json['localPath'] as String?,
    bpm: (json['bpm'] as num?)?.toDouble(),
    isLiked: (json['isLiked'] as bool?) ?? false,
    tags: json['tags'] is List
        ? List<String>.unmodifiable((json['tags'] as List).whereType<String>())
        : const <String>[],
    year: (json['year'] as num?)?.toInt(),
    explicit: (json['explicit'] as bool?) ?? false,
    label: json['label'] as String?,
    bitrateKbps: (json['bitrateKbps'] as num?)?.toInt(),
  );
}

class Playlist {
  const Playlist({
    required this.id,
    required this.source,
    required this.name,
    this.description,
    this.coverUrl,
    this.tracks = const <Track>[],
  });

  final String id;
  final String source;
  final String name;
  final String? description;
  final String? coverUrl;
  final List<Track> tracks;

  String get key => '$source:$id';
}

/// Stored OAuth / cookie credentials for a music source plugin.
/// Never logged or serialized unencrypted by default.
class AuthSession {
  const AuthSession({
    required this.accessToken,
    this.refreshToken,
    this.expiresAt,
    this.accountId,
    this.cookies,
  });

  final String accessToken;
  final String? refreshToken;
  final DateTime? expiresAt;
  final String? accountId;
  final String? cookies;

  bool get isExpired {
    final expiry = expiresAt;
    if (expiry == null) return false;
    return DateTime.now().isAfter(expiry);
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'accessToken': accessToken,
    if (refreshToken != null) 'refreshToken': refreshToken,
    if (expiresAt != null) 'expiresAt': expiresAt!.toIso8601String(),
    if (accountId != null) 'accountId': accountId,
    if (cookies != null) 'cookies': cookies,
  };

  factory AuthSession.fromJson(Map<String, dynamic> json) => AuthSession(
    accessToken: json['accessToken'] as String,
    refreshToken: json['refreshToken'] as String?,
    expiresAt: json['expiresAt'] != null
        ? DateTime.tryParse(json['expiresAt'] as String)
        : null,
    accountId: json['accountId'] as String?,
    cookies: json['cookies'] as String?,
  );
}

/// Platform-agnostic OAuth / WebView presentation request initiated by a plugin.
class AuthRequest {
  const AuthRequest({
    required this.sourceId,
    required this.authorizationUrl,
    required this.redirectUriPrefix,
    this.captureCookies = false,
  });

  final String sourceId;
  final Uri authorizationUrl;
  final String redirectUriPrefix;
  final bool captureCookies;
}

class AuthResult {
  const AuthResult({
    this.callbackUri,
    this.resolvedRedirectUri,
    this.cookies,
    this.manualToken,
  });

  final Uri? callbackUri;
  final String? resolvedRedirectUri;
  final String? cookies;
  final String? manualToken;
}

/// UI-decoupled OAuth presenter implemented on mobile (WebView) and desktop
/// (system browser + loopback redirect) in Stage 3.
abstract interface class AuthPresenter {
  Future<AuthResult?> presentAuth(AuthRequest request);
}

/// Secure token storage abstraction backed by `flutter_secure_storage` in Stage 3.
abstract interface class TokenVault {
  static const serviceName = 'security:token_vault';

  Future<AuthSession?> readSession(String sourceId);
  Future<void> saveSession(String sourceId, AuthSession session);
  Future<void> deleteSession(String sourceId);
}

/// In-memory [TokenVault] useful for headless tests and default fallback.
class InMemoryTokenVault implements TokenVault {
  final Map<String, AuthSession> _store = <String, AuthSession>{};

  @override
  Future<AuthSession?> readSession(String sourceId) async => _store[sourceId];

  @override
  Future<void> saveSession(String sourceId, AuthSession session) async {
    _store[sourceId] = session;
  }

  @override
  Future<void> deleteSession(String sourceId) async {
    _store.remove(sourceId);
  }
}
