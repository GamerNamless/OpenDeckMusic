import 'dart:convert';
import 'dart:io';

import 'package:opendeck_kernel/kernel.dart';
import 'package:opendeck_music_source_api/music_source_api.dart';

/// Offline local-files [MusicSource] plugin scanning configured audio directories.
class LocalFilesMusicSource implements MusicSource {
  LocalFilesMusicSource({
    required List<String> directories,
    this.filterAdsEnabled = true,
  }) : _directories = List<String>.unmodifiable(directories);

  static const sourceKey = 'local';
  static const Set<String> _supportedExtensions = <String>{
    '.mp3',
    '.flac',
    '.m4a',
    '.ogg',
    '.wav',
    '.aac',
  };

  final List<String> _directories;
  final Set<String> _likedIds = <String>{};

  @override
  final bool filterAdsEnabled;

  @override
  String get id => sourceKey;

  @override
  String get displayName => 'Локальные файлы';

  @override
  Set<PluginCapability> get capabilities => const {
    PluginCapability.recommendations,
    PluginCapability.likes,
    PluginCapability.playlists,
    PluginCapability.search,
    PluginCapability.localFiles,
  };

  @override
  Future<bool> isAuthenticated() async => true;

  @override
  Future<void> authenticate(AuthPresenter presenter) async {}

  @override
  Future<void> logout() async {}

  @override
  Stream<Track> getRecommendations() => _scanAllTracks();

  @override
  Stream<Track> getLiked() async* {
    await for (final track in _scanAllTracks()) {
      if (_likedIds.contains(track.sourceId)) {
        yield track.copyWith(isLiked: true);
      }
    }
  }

  @override
  Future<List<Playlist>> getUserPlaylists() async {
    final playlists = <Playlist>[];
    for (final dirPath in _directories) {
      final dir = Directory(dirPath);
      if (!dir.existsSync()) continue;
      final folderName = dir.uri.pathSegments
          .where((segment) => segment.isNotEmpty)
          .lastOrNull;
      playlists.add(
        Playlist(
          id: dir.absolute.path,
          source: id,
          name: folderName ?? dirPath,
        ),
      );
    }
    return playlists;
  }

  @override
  Future<Playlist> getPlaylist(String playlistId) async {
    final tracks = await _scanDirectory(Directory(playlistId)).toList();
    return Playlist(
      id: playlistId,
      source: id,
      name: playlistId,
      tracks: tracks,
    );
  }

  @override
  Future<List<Track>> search(String query) async {
    final normalized = query.trim().toLowerCase();
    if (normalized.isEmpty) return const <Track>[];
    final matches = <Track>[];
    await for (final track in _scanAllTracks()) {
      if (track.title.toLowerCase().contains(normalized) ||
          track.artist.toLowerCase().contains(normalized) ||
          (track.album?.toLowerCase().contains(normalized) ?? false)) {
        matches.add(track);
      }
    }
    return matches;
  }

  @override
  Future<Track> getTrack(String trackId) async {
    final file = File(trackId);
    if (!file.existsSync()) {
      throw StateError('Local audio file not found: $trackId');
    }
    return _buildTrack(file);
  }

  @override
  Future<void> toggleLike(String trackId, {required bool liked}) async {
    if (liked) {
      _likedIds.add(trackId);
    } else {
      _likedIds.remove(trackId);
    }
  }

  @override
  Future<PlaybackSource> resolvePlayback(String trackId) async {
    final file = File(trackId);
    if (!file.existsSync()) {
      return UnavailablePlaybackSource('File missing: $trackId');
    }
    return LocalFileSource(file.absolute.path);
  }

  Stream<Track> _scanAllTracks() async* {
    for (final dirPath in _directories) {
      yield* _scanDirectory(Directory(dirPath));
    }
  }

  Stream<Track> _scanDirectory(Directory dir) async* {
    if (!dir.existsSync()) return;
    final stack = <Directory>[dir];
    while (stack.isNotEmpty) {
      final current = stack.removeLast();
      List<FileSystemEntity> entries;
      try {
        entries = current.listSync(recursive: false, followLinks: false);
      } on FileSystemException {
        // Skip OS-protected folders / Windows junctions without failing scan.
        continue;
      }
      for (final entity in entries) {
        if (entity is Directory) {
          stack.add(entity);
        } else if (entity is File) {
          final lower = entity.path.toLowerCase();
          final supported = _supportedExtensions.any(lower.endsWith);
          if (!supported) continue;
          try {
            yield _buildTrack(entity);
          } catch (_) {
            // Skip unreadable or malformed audio files without aborting scan.
          }
        }
      }
    }
  }

  Track _buildTrack(File file) {
    final absPath = file.absolute.path;
    final id3 = _tryReadId3v1(file);
    final fileName = file.uri.pathSegments.isNotEmpty
        ? file.uri.pathSegments.last
        : absPath;
    final dotIdx = fileName.lastIndexOf('.');
    final stem = dotIdx > 0 ? fileName.substring(0, dotIdx) : fileName;

    var artist = id3?.artist ?? '';
    var title = id3?.title ?? '';
    if (title.isEmpty) {
      final split = stem.split(' - ');
      if (split.length >= 2) {
        artist = artist.isEmpty ? split.first.trim() : artist;
        title = split.sublist(1).join(' - ').trim();
      } else {
        title = stem.trim();
      }
    }

    final ext = dotIdx > 0 ? fileName.substring(dotIdx + 1).toLowerCase() : '';
    final tags = <String>{
      if (ext.isNotEmpty) ext,
      if (id3?.genre != null && id3!.genre!.isNotEmpty)
        id3.genre!.toLowerCase(),
    };
    final parentName = file.parent.uri.pathSegments
        .where((s) => s.isNotEmpty)
        .lastOrNull;
    if (parentName != null &&
        parentName.isNotEmpty &&
        parentName.toLowerCase() != 'music') {
      tags.add(parentName.toLowerCase());
    }

    return Track(
      sourceId: absPath,
      source: id,
      title: title.isEmpty ? fileName : title,
      artist: artist.isEmpty ? 'Local Artist' : artist,
      album: id3?.album,
      localPath: absPath,
      isLiked: _likedIds.contains(absPath),
      tags: List<String>.unmodifiable(tags),
      year: id3?.year,
      playbackSource: LocalFileSource(absPath),
    );
  }

  static const Map<int, String> _id3Genres = <int, String>{
    0: 'Blues',
    1: 'Classic Rock',
    2: 'Country',
    3: 'Dance',
    4: 'Disco',
    5: 'Funk',
    6: 'Grunge',
    7: 'Hip-Hop',
    8: 'Jazz',
    9: 'Metal',
    10: 'New Age',
    11: 'Oldies',
    13: 'Pop',
    14: 'R&B',
    15: 'Rap',
    16: 'Reggae',
    17: 'Rock',
    18: 'Techno',
    19: 'Industrial',
    20: 'Alternative',
    22: 'Death Metal',
    24: 'Soundtrack',
    26: 'Ambient',
    27: 'Trip-Hop',
    31: 'Trance',
    32: 'Classical',
    33: 'Instrumental',
    35: 'House',
    36: 'Game',
    40: 'AlternRock',
    43: 'Punk',
    52: 'Electronic',
    53: 'Pop-Folk',
    54: 'Eurodance',
    79: 'Hard Rock',
    80: 'Folk',
    127: 'Drum & Bass',
    131: 'Indie',
    137: 'Heavy Metal',
    145: 'Post-Rock',
  };

  static ({
    String title,
    String artist,
    String? album,
    int? year,
    String? genre,
  })?
  _tryReadId3v1(File file) {
    try {
      final len = file.lengthSync();
      if (len < 128) return null;
      final raf = file.openSync();
      try {
        raf.setPositionSync(len - 128);
        final bytes = raf.readSync(128);
        if (bytes.length < 128) return null;
        if (bytes[0] != 0x54 || bytes[1] != 0x41 || bytes[2] != 0x47) {
          return null; // Not 'TAG'
        }
        String decodeField(int start, int length) {
          final slice = bytes.sublist(start, start + length);
          final end = slice.indexOf(0);
          final clean = end >= 0 ? slice.sublist(0, end) : slice;
          return latin1.decode(clean, allowInvalid: true).trim();
        }

        final title = decodeField(3, 30);
        final artist = decodeField(33, 30);
        final album = decodeField(63, 30);
        final yearStr = decodeField(93, 4);
        final year = int.tryParse(yearStr);
        final genreCode = bytes[127];
        final genre = _id3Genres[genreCode];
        if (title.isEmpty && artist.isEmpty) return null;
        return (
          title: title,
          artist: artist,
          album: album.isEmpty ? null : album,
          year: (year != null && year >= 1900 && year <= 2100) ? year : null,
          genre: genre,
        );
      } finally {
        raf.closeSync();
      }
    } catch (_) {
      return null;
    }
  }
}

/// Plugin `music_source:local_files` mounting [LocalFilesMusicSource].
class LocalFilesMusicSourcePlugin implements Plugin {
  static const pluginId = 'music_source:local_files';
  static const serviceName = 'music_source:local_files';

  @override
  String get id => pluginId;

  @override
  String get version => '0.1.0';

  @override
  Future<void> apply(AppContext ctx) async {
    final filterAds = ctx.configValue<bool>('filterAds', true)!;
    final hasExplicitDirs = ctx.config.containsKey('directories');
    final rawDirs = ctx.config['directories'];
    final dirs = hasExplicitDirs && rawDirs is List
        ? rawDirs.whereType<String>().toList()
        : _defaultMusicDirectories();

    ctx.provide<MusicSource>(
      serviceName,
      LocalFilesMusicSource(directories: dirs, filterAdsEnabled: filterAds),
    );
  }

  static List<String> _defaultMusicDirectories() {
    if (Platform.isAndroid) {
      // Scoped storage exposes shared media through these standard folders
      // once READ_MEDIA_AUDIO / READ_EXTERNAL_STORAGE is granted. Do not check
      // existence here: the permission dialog may be answered after the
      // plugin mounts, and the scan itself already tolerates missing folders.
      final root =
          Platform.environment['EXTERNAL_STORAGE'] ?? '/storage/emulated/0';
      return <String>['$root/Music', '$root/Audio', '$root/Download'];
    }

    final candidates = <String>[];
    final userProfile = Platform.environment['USERPROFILE'];
    final home = Platform.environment['HOME'];
    if (Platform.isWindows && userProfile != null && userProfile.isNotEmpty) {
      candidates.add('$userProfile\\Music');
    } else if (home != null && home.isNotEmpty) {
      candidates.add('$home/Music');
    }
    return candidates.where((p) => Directory(p).existsSync()).toList();
  }

  @override
  Future<void> dispose() async {}
}
