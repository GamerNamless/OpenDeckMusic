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
    return Playlist(id: playlistId, source: id, name: playlistId, tracks: tracks);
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
          yield _buildTrack(entity);
        }
      }
    }
  }

  Track _buildTrack(File file) {
    final absPath = file.absolute.path;
    final id3 = _tryReadId3v1(file);
    final fileName = file.uri.pathSegments.isNotEmpty
        ? Uri.decodeComponent(file.uri.pathSegments.last)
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

    return Track(
      sourceId: absPath,
      source: id,
      title: title.isEmpty ? fileName : title,
      artist: artist.isEmpty ? 'Local Artist' : artist,
      album: id3?.album,
      localPath: absPath,
      isLiked: _likedIds.contains(absPath),
      playbackSource: LocalFileSource(absPath),
    );
  }

  static ({String title, String artist, String? album})? _tryReadId3v1(
    File file,
  ) {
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
        if (title.isEmpty && artist.isEmpty) return null;
        return (
          title: title,
          artist: artist,
          album: album.isEmpty ? null : album,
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
