import 'dart:io';

import 'package:opendeck_kernel/kernel.dart';
import 'package:opendeck_music_source_api/music_source_api.dart';
import 'package:opendeck_plugin_exporter_zip/exporter_zip.dart';
import 'package:share_plus/share_plus.dart';

import '../../data/local/isar_service.dart';

class ExportLibraryResult {
  const ExportLibraryResult({
    required this.zipFile,
    required this.tracksCount,
    required this.playlistsCount,
    required this.likesCount,
    required this.audioFilesCount,
    required this.includedEncryptedTokens,
    this.includedSettings = false,
  });

  final File zipFile;
  final int tracksCount;
  final int playlistsCount;
  final int likesCount;
  final int audioFilesCount;
  final bool includedEncryptedTokens;
  final bool includedSettings;
}

/// Exports the entire library (tracks, playlists, likes as cross-platform JSON +
/// cached audio files + opt-in encrypted OAuth tokens) into a single portable ZIP.
class ExportLibraryUseCase {
  ExportLibraryUseCase({
    required this._context,
    required this._isar,
  });

  final AppContext _context;
  final IsarService _isar;

  Future<ExportLibraryResult> execute({
    required Directory outputDirectory,
    bool includeEncryptedTokens = false,
    String? passphrase,
    Map<String, dynamic>? settings,
    bool shareFile = false,
    String? fileName,
  }) async {
    final exporter = _context.get<ExporterService>(ExporterService.serviceName);

    final tracks = await _isar.exportTracksJson();
    final playlists = await _isar.exportPlaylistsJson();
    final likes = await _isar.exportLikesJson();

    final cacheFiles = <String, File>{};
    final exportedTracks = <Map<String, dynamic>>[];
    for (final rawTrack in tracks) {
      final track = Map<String, dynamic>.from(rawTrack);
      final path = track['localPath'] as String?;
      if (path != null && path.isNotEmpty) {
        final file = File(path);
        if (file.existsSync()) {
          final rawBase = path.replaceAll('\\', '/').split('/').last.trim();
          var archiveName = rawBase;
          if (cacheFiles.containsKey(archiveName) &&
              cacheFiles[archiveName]!.absolute.path != file.absolute.path) {
            final dot = rawBase.lastIndexOf('.');
            final ext = dot > 0 ? rawBase.substring(dot) : '.m4a';
            final key = (track['trackKey']?.toString() ?? 'track').replaceAll(
              RegExp(r'[^a-zA-Z0-9_-]'),
              '_',
            );
            archiveName = '$key$ext';
            var suffix = 1;
            while (cacheFiles.containsKey(archiveName)) {
              archiveName = '${key}_${suffix++}$ext';
            }
            track['localPath'] = archiveName;
          }
          cacheFiles[archiveName] = file;
        }
      }
      exportedTracks.add(track);
    }

    final catalog = MusicSourceCatalog(_context);
    final serviceIds = catalog.sources.map((s) => s.id).toList();

    Map<String, dynamic>? encryptedTokensEnvelope;
    if (includeEncryptedTokens) {
      if (passphrase == null || passphrase.trim().isEmpty) {
        throw ArgumentError(
          'Для шифрованного экспорта токенов необходимо указать пароль.',
        );
      }
      final vault = _context.tryGet<TokenVault>(TokenVault.serviceName);
      if (vault != null) {
        final rawSessions = <String, Map<String, dynamic>>{};
        for (final sourceId in serviceIds) {
          final session = await vault.readSession(sourceId);
          if (session != null) {
            rawSessions[sourceId] = session.toJson();
          }
        }
        if (rawSessions.isNotEmpty) {
          encryptedTokensEnvelope = TokenBackupCrypto.encryptSessions(
            sessions: rawSessions,
            passphrase: passphrase,
          );
        }
      }
    }

    final zipFile = await exporter.exportZip(
      outputDir: outputDirectory,
      fileName: fileName,
      payload: LibraryBackupPayload(
        services: serviceIds,
        tracks: exportedTracks,
        playlists: playlists,
        likes: likes,
        cacheFiles: cacheFiles,
        encryptedTokensEnvelope: encryptedTokensEnvelope,
        settings: settings,
      ),
    );

    if (shareFile) {
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(zipFile.path)],
          subject: 'OpenDeck Music Backup',
          text: 'Резервная копия медиатеки OpenDeck Music',
        ),
      );
    }

    return ExportLibraryResult(
      zipFile: zipFile,
      tracksCount: tracks.length,
      playlistsCount: playlists.length,
      likesCount: likes.length,
      audioFilesCount: cacheFiles.length,
      includedEncryptedTokens: encryptedTokensEnvelope != null,
      includedSettings: settings != null,
    );
  }
}
